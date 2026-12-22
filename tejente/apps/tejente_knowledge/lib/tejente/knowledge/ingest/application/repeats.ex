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
  # yet. `replays` are the claims the segment being run again had already proposed, by `ref`.
  defstruct groups: %{}, ids: %{}, replays: %{}

  # How many texts go to the embedder at a time when an import resumes.
  @batch 96

  @standing [:proposed, :active, :suspect, :disputed]

  @doc "What the job has proposed so far: empty on its first run."
  @spec load(Deps.t(), map()) :: %__MODULE__{}
  def load(_d, %{mode: :pre_extracted}), do: %__MODULE__{}

  def load(d, job) do
    {current, earlier} =
      d.claims.list(d.scope, %{source_location: job.location})
      |> Enum.filter(&(&1.import && &1.import[:job] == job.id && &1.import[:ref]))
      |> Enum.split_with(&(segment_of(&1) >= job.next_segment))

    earlier =
      earlier
      |> Enum.reject(&(&1.state == :rejected))
      |> Enum.sort_by(&order/1)

    vectors =
      earlier
      |> Enum.chunk_every(@batch)
      |> Enum.flat_map(&Context.embed!(d, Enum.map(&1, fn c -> c.text end), :document))

    known = %__MODULE__{replays: Map.new(current, &{&1.import.ref, &1})}

    earlier
    |> Enum.zip(vectors)
    |> Enum.reduce(known, fn {claim, vector}, known ->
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
      | groups: Map.update(known.groups, {area, Facts.key(text)}, [entry], &[entry | &1])
    }
  end

  @spec proposed(%__MODULE__{}, String.t(), String.t()) :: %__MODULE__{}
  def proposed(known, ref, claim_id), do: put_in(known.ids[ref], claim_id)

  @spec dropped(%__MODULE__{}, String.t()) :: %__MODULE__{}
  def dropped(known, ref), do: put_in(known.ids[ref], :dropped)

  @doc "The `ref` of the first standing proposal that says what `text` says, for `area`, or nil."
  @spec match(Deps.t(), %__MODULE__{}, String.t(), String.t(), [float()]) :: String.t() | nil
  def match(d, known, area, text, vector) do
    packed = pack(vector)

    known.groups
    |> Map.get({area, Facts.key(text)}, [])
    |> Enum.filter(fn {_ref, other} ->
      dot(packed, other, 0.0) >= d.config.duplicate_threshold
    end)
    # the group is newest first
    |> Enum.reverse()
    |> Enum.find_value(fn {ref, _} -> if stands?(d, known.ids[ref], area), do: ref end)
  end

  # Read again when it is matched: it may have been decided while the import runs. An approved one still
  # takes citations (a change is absorbed into its claim), a rejected one does not.
  defp stands?(_d, nil, _area), do: true
  defp stands?(_d, :dropped, _area), do: false

  defp stands?(d, claim_id, area) do
    case d.claims.get(d.scope, claim_id) do
      nil ->
        false

      %{kind: :change, state: :archived, merged_into: into} = claim ->
        claim.area == area and into != nil

      claim ->
        claim.area == area and claim.state in @standing
    end
  end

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
