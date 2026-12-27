defmodule Tejente.Knowledge.Ingest.Application.Repeats do
  @moduledoc """
  The proposals of one import, to find the claim a document says again (IN21, ADR-101). A repetition is
  what the present rule for duplicates calls the same: at least `duplicate_threshold` close and the same
  figures and negations (`Facts.same?/2`), for the same area, and by a proposal of this import that
  still stands.

  Kept in memory while the job runs and built again when it resumes: nothing is stored. Vectors are kept
  as 32-bit floats of length one, grouped by area and facts, so a candidate is compared only with what
  could be the same.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.Facts

  # `ids` says what became of each `ref`: its claim, `:dropped`, or nothing while it is not proposed
  # yet. `texts` is what each proposal says. `replays` are the claims the segment being run again had
  # already proposed, by `ref`, each with its vector.
  defstruct groups: %{}, ids: %{}, texts: %{}, replays: %{}

  # How many texts go to the embedder at a time when an import resumes.
  @batch 96

  @standing [:proposed, :active, :suspect, :disputed]

  @doc "The `ref` of candidate `n` of segment `index`."
  @spec ref(map()) :: String.t()
  def ref(%{index: index, n: n}), do: "#{index}:#{n}"

  @doc "What the job has proposed so far: empty on its first run."
  @spec load(Deps.t(), map()) :: %__MODULE__{}
  def load(_d, %{mode: :pre_extracted}), do: %__MODULE__{}

  def load(d, job) do
    {current, earlier} =
      d.claims.list(d.scope, %{source_location: job.location})
      |> Enum.filter(&(&1.import && &1.import[:job] == job.id && &1.import[:ref]))
      |> Enum.split_with(&(segment_of(&1) >= job.next_segment))

    # each with the vector of its own text, never with one of what the model answers now
    proposed =
      Enum.sort_by(Enum.reject(earlier, &(&1.state == :rejected)) ++ current, &order/1)

    vectors =
      proposed
      |> Enum.chunk_every(@batch)
      |> Enum.flat_map(&Context.embed!(d, Enum.map(&1, fn c -> c.text end), :document))

    replayed = MapSet.new(current, & &1.id)

    proposed
    |> Enum.zip(vectors)
    |> Enum.reduce(%__MODULE__{}, fn {claim, vector}, known ->
      known =
        if claim.id in replayed,
          do: put_in(known.replays[claim.import.ref], {claim, vector}),
          else: known

      known
      |> add(claim.import.ref, claim.area, claim.text, vector)
      |> proposed(claim.import.ref, claim.id)
    end)
  end

  defp segment_of(claim), do: claim |> order() |> elem(0)

  defp order(%{import: %{ref: ref}}) do
    [segment, n] = String.split(ref, ":")
    {String.to_integer(segment), String.to_integer(n)}
  end

  @spec add(%__MODULE__{}, String.t(), String.t(), String.t(), [float()]) :: %__MODULE__{}
  def add(known, ref, area, text, vector) do
    entry = {ref, pack(vector)}

    %{
      known
      | groups: Map.update(known.groups, {area, Facts.key(text)}, [entry], &[entry | &1]),
        texts: Map.put(known.texts, ref, String.trim(text))
    }
  end

  @spec proposed(%__MODULE__{}, String.t(), String.t()) :: %__MODULE__{}
  def proposed(known, ref, claim_id), do: put_in(known.ids[ref], claim_id)

  @spec dropped(%__MODULE__{}, String.t()) :: %__MODULE__{}
  def dropped(known, ref), do: put_in(known.ids[ref], :dropped)

  @doc "How close the proposal `ref` is to what `text` says, for `area`, or nil when it is not the same."
  @spec closeness(Deps.t(), %__MODULE__{}, String.t(), String.t(), String.t(), [float()]) ::
          float() | nil
  def closeness(d, known, ref, area, text, vector) do
    with {_ref, other} <-
           List.keyfind(Map.get(known.groups, {area, Facts.key(text)}, []), ref, 0),
         score when score >= d.config.duplicate_threshold <- dot(pack(vector), other, 0.0) do
      score
    else
      _ -> nil
    end
  end

  @doc "The `ref` of the first standing proposal that says what `text` says, for `area`, or nil."
  @spec match(Deps.t(), map(), %__MODULE__{}, String.t(), String.t(), [float()]) ::
          String.t() | nil
  def match(d, job, known, area, text, vector) do
    packed = pack(vector)

    known.groups
    |> Map.get({area, Facts.key(text)}, [])
    |> Enum.filter(fn {_ref, other} ->
      dot(packed, other, 0.0) >= d.config.duplicate_threshold
    end)
    # the group is newest first
    |> Enum.reverse()
    |> Enum.find_value(fn {ref, _} -> if open?(d, job, known, ref, area), do: ref end)
  end

  # one not proposed yet may be repeated: what becomes of it is seen when the citation is written
  defp open?(d, job, known, ref, area) do
    case known.ids[ref] do
      nil -> true
      :dropped -> false
      id -> stands?(d, d.scope, job, id, area, known.texts[ref])
    end
  end

  @doc """
  Whether the proposal `claim_id`, made to say `text` for `area`, can still take a citation: it is
  waiting or published and the claim that would show it still says so, from this document. A rejected or
  archived one does not, nor an absorbed change whose claim was changed again. Read with the transaction
  of the write, so that nothing is decided in between.
  """
  @spec stands?(Deps.t(), term(), map(), String.t(), String.t(), String.t()) :: boolean()
  def stands?(d, reader, job, claim_id, area, text) do
    case d.claims.get(reader, claim_id) do
      %{area: ^area, kind: :change, state: :archived, merged_into: into} = change
      when is_binary(into) ->
        shown = d.claims.get(reader, into)

        shown != nil and shown.state in @standing and shown.text == change.text and
          shown.source == change.source

      %{area: ^area, state: state} = claim when state in @standing ->
        claim.text == text and document(claim.source) == document(job)

      _ ->
        false
    end
  end

  defp document(%{document_id: id, document_version: version}) when is_binary(id),
    do: {id, version}

  defp document(_none), do: nil

  defp pack(vector) do
    norm = :math.sqrt(Enum.reduce(vector, 0.0, &(&1 * &1 + &2)))
    norm = if norm == 0.0, do: 1.0, else: norm
    for x <- vector, into: <<>>, do: <<x / norm::float-32>>
  end

  # float rounding must not put two identical texts under a threshold of 1.0
  defp dot(<<a::float-32, rest_a::binary>>, <<b::float-32, rest_b::binary>>, sum),
    do: dot(rest_a, rest_b, sum + a * b)

  defp dot(_a, _b, sum), do: Float.round(sum, 6)
end
