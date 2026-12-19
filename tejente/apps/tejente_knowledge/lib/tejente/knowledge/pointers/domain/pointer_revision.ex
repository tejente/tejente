defmodule Tejente.Knowledge.Pointers.Domain.PointerRevision do
  @moduledoc """
  One version of the instructions of a pointer (PT4–PT7, ADR-061): what an agent follows to reach the destination.
  Pure.

  Fields: `mcp` (`%{name, source}`: the name of the MCP and where to get it), `locator` (a URL or a path), `tool`,
  `params` (text to text), `skill` (`%{area, name, channel}`: a reference to a skill of the library, `stable` by
  default), `procedure` (text), `access_note` (which account gets in and who may, in text) and `contact` (an e-mail
  or channel of an external person: **personal data**, see `personal_fields/0`).

  States: `pending` → `approved` or `rejected`. Only the owner of the area decides; the last `approved` one rules
  and only one is `pending` per pointer. What a revision must carry depends on the kind of the destination
  (`profile/2`): a system needs `mcp` and `tool`; an external person `contact` and `skill` or `procedure`; an external
  document `skill` or `procedure`; a generic entity `procedure`; a member and a custody document nothing.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :pointer_id, :area, :author, :created_at]
  defstruct [
    :id,
    :pointer_id,
    :area,
    :mcp,
    :locator,
    :tool,
    :skill,
    :procedure,
    :access_note,
    :contact,
    :author,
    :created_at,
    :decided_by,
    :decided_at,
    :reason,
    params: %{},
    state: :pending
  ]

  @type t :: %__MODULE__{}
  @type profile :: :system | :member | :external_person | :custody | :external_document | :generic

  @fields [:mcp, :locator, :tool, :params, :skill, :procedure, :access_note, :contact]
  @personal [:contact]
  @max_short 200
  @max_source 500
  @max_locator 500
  @max_params 20
  @max_param_key 64
  @max_param_value 500
  @max_procedure 4000
  @max_note 1000
  @channels [:stable, :beta]

  def fields, do: @fields
  def states, do: [:pending, :approved, :rejected]

  @doc "The fields that are personal data (they are marked wherever they are shown)."
  def personal_fields, do: @personal

  @doc "The kind of destination that decides what is needed, from the kind of its entity and its `person_kind` or `document_kind`."
  @spec profile(atom(), atom() | nil) :: profile()
  def profile(:system, _sub), do: :system
  def profile(:person, :member), do: :member
  def profile(:person, _external), do: :external_person
  def profile(:document, :custody), do: :custody
  def profile(:document, _external), do: :external_document
  def profile(_generic, _sub), do: :generic

  @doc """
  The first revision of a pointer, `pending`. `attrs`: `id`, `pointer_id`, `area`, `by`, `at` and the fields of the
  instructions; `profile` is the kind of the destination.
  """
  @spec propose(map(), profile()) :: {:ok, t()} | {:error, DomainError.t()}
  def propose(attrs, profile) do
    with {:ok, fields} <- normalize(Map.take(attrs, @fields)),
         :ok <- check_profile(complete(fields), profile) do
      {:ok, build(attrs, complete(fields))}
    end
  end

  @doc """
  A change of instructions: what is sent replaces what `base` (the instructions that rule now) has, field by field;
  an empty text, `%{}` or an empty object clears one. Returns the new `pending` revision, or an error when nothing
  changes or the result lacks what the destination needs.
  """
  @spec change(t() | nil, map(), map(), profile()) :: {:ok, t()} | {:error, DomainError.t()}
  def change(base, given, attrs, profile) do
    with {:ok, fields} <- normalize(Map.take(given, @fields)),
         merged = Map.merge(instructions(base), fields),
         :ok <- changed(instructions(base), merged),
         :ok <- check_profile(complete(merged), profile) do
      {:ok, build(attrs, complete(merged))}
    end
  end

  @doc "The instruction fields of a revision (or of nothing), as a map with every field."
  @spec instructions(t() | nil) :: map()
  def instructions(nil), do: complete(%{})
  def instructions(%__MODULE__{} = revision), do: complete(Map.take(revision, @fields))

  @doc "The texts the forbidden data of the area looks at: `params` (keys and values), `procedure` and `access_note`."
  @spec forbidden_texts(map()) :: [String.t()]
  def forbidden_texts(fields) do
    params = for {k, v} <- fields[:params] || %{}, text <- [k, v], do: to_string(text)
    params ++ Enum.reject([fields[:procedure], fields[:access_note]], &is_nil/1)
  end

  @doc "The names of the fields that differ between two instruction maps."
  @spec diff(map(), map()) :: [atom()]
  def diff(old, new), do: for(f <- @fields, Map.get(old, f) != Map.get(new, f), do: f)

  @doc "The owner approves a pending revision: it rules from now on."
  @spec approve(t(), String.t(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def approve(%__MODULE__{state: :pending} = revision, by, at),
    do: {:ok, %{revision | state: :approved, decided_by: by, decided_at: at}}

  def approve(%__MODULE__{} = revision, _by, _at), do: not_pending(revision)

  @doc "The owner rejects a pending revision; the reason is required."
  @spec reject(t(), String.t(), DateTime.t(), String.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def reject(%__MODULE__{state: :pending} = revision, by, at, reason) do
    if String.trim(to_string(reason || "")) == "" do
      {:error, DomainError.new(:reason_required, ~s("reject" requires a reason))}
    else
      {:ok,
       %{
         revision
         | state: :rejected,
           decided_by: by,
           decided_at: at,
           reason: String.trim(reason)
       }}
    end
  end

  def reject(%__MODULE__{} = revision, _by, _at, _reason), do: not_pending(revision)

  @doc """
  The revision with no instruction left, personal data included, when the destination of its pointer is deleted
  (SPRINT-027). A pending one is `rejected`: there is nothing to approve.
  """
  @spec scrub(t()) :: t()
  def scrub(%__MODULE__{} = r) do
    blank = Map.new(@fields, &{&1, nil})
    state = if r.state == :pending, do: :rejected, else: r.state
    struct!(r, %{blank | params: %{}} |> Map.merge(%{reason: nil, state: state}))
  end

  @doc """
  A revision as it is shown: what an agent follows (and which of it is personal data: `personal_data`), without the
  empty fields.
  """
  @spec view(t()) :: map()
  def view(%__MODULE__{} = r) do
    personal = for f <- @personal, Map.get(r, f), do: Atom.to_string(f)

    %{
      id: r.id,
      state: r.state,
      mcp: r.mcp,
      locator: r.locator,
      tool: r.tool,
      params: if(r.params == %{}, do: nil, else: r.params),
      skill: r.skill,
      procedure: r.procedure,
      access_note: r.access_note,
      contact: r.contact,
      personal_data: if(personal == [], do: nil, else: personal),
      author: r.author,
      created_at: r.created_at,
      decided_by: r.decided_by,
      decided_at: r.decided_at,
      reason: r.reason
    }
    |> Map.reject(fn {_k, v} -> is_nil(v) end)
  end

  @doc "The revision that rules: the last approved one, or nil."
  @spec current([t()]) :: t() | nil
  def current(revisions), do: revisions |> Enum.filter(&(&1.state == :approved)) |> List.last()

  @doc "The revision waiting for the owner, or nil (there is at most one)."
  @spec pending([t()]) :: t() | nil
  def pending(revisions), do: Enum.find(revisions, &(&1.state == :pending))

  # ── fields ─────────────────────────────────────────────────────────────────────────────────

  defp build(attrs, fields) do
    struct!(
      __MODULE__,
      Map.merge(fields, %{
        id: attrs.id,
        pointer_id: attrs.pointer_id,
        area: attrs.area,
        author: attrs.by,
        created_at: attrs.at
      })
    )
  end

  defp complete(fields), do: Map.merge(%{params: %{}}, Map.take(fields, @fields))

  # The fields that came, checked; a field not sent is not in the result, one cleared is `nil` (`%{}` for params).
  defp normalize(given) do
    Enum.reduce_while(given, {:ok, %{}}, fn {field, value}, {:ok, acc} ->
      case field(field, value) do
        {:ok, normal} -> {:cont, {:ok, Map.put(acc, field, normal)}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp field(:mcp, value), do: mcp(value)
  defp field(:locator, value), do: text(value, "locator", @max_locator)
  defp field(:tool, value), do: text(value, "tool", @max_short)
  defp field(:params, value), do: params(value)
  defp field(:skill, value), do: skill(value)
  defp field(:procedure, value), do: text(value, "procedure", @max_procedure)
  defp field(:access_note, value), do: text(value, "access_note", @max_note)
  defp field(:contact, value), do: text(value, "contact", @max_short)

  defp text(nil, _field, _max), do: {:ok, nil}

  defp text(value, field, max) when is_binary(value) do
    text = String.trim(value)

    cond do
      text == "" -> {:ok, nil}
      String.length(text) > max -> invalid("#{field} has at most #{max} characters")
      true -> {:ok, text}
    end
  end

  defp text(_value, field, _max), do: invalid("#{field} is a text")

  defp mcp(nil), do: {:ok, nil}
  defp mcp(%{} = given) when map_size(given) == 0, do: {:ok, nil}

  defp mcp(%{} = given) do
    with {:ok, name} <- text(given[:name], "mcp.name", @max_short),
         {:ok, source} <- text(given[:source], "mcp.source", @max_source) do
      if name,
        do: {:ok, Map.reject(%{name: name, source: source}, fn {_k, v} -> is_nil(v) end)},
        else:
          invalid(
            "mcp needs name (the name of the MCP) and, if it is not obvious, source (where to get it)"
          )
    end
  end

  defp mcp(_value), do: invalid("mcp is an object with name and source")

  defp params(nil), do: {:ok, %{}}

  defp params(%{} = given) do
    cond do
      map_size(given) > @max_params ->
        invalid("params has at most #{@max_params} entries")

      not Enum.all?(given, fn {k, v} -> (is_binary(k) or is_atom(k)) and is_binary(v) end) ->
        invalid("params is an object of text to text, e.g. customer: {externalId}")

      true ->
        given
        |> Map.new(fn {k, v} -> {to_string(k), String.trim(v)} end)
        |> check_params()
    end
  end

  defp params(_value), do: invalid("params is an object of text to text")

  defp check_params(params) do
    cond do
      Enum.any?(params, fn {k, _v} -> k == "" or String.length(k) > @max_param_key end) ->
        invalid("a name in params is 1 to #{@max_param_key} characters")

      Enum.any?(params, fn {_k, v} -> String.length(v) > @max_param_value end) ->
        invalid("a value in params has at most #{@max_param_value} characters")

      true ->
        {:ok, params}
    end
  end

  defp skill(nil), do: {:ok, nil}
  defp skill(%{} = given) when map_size(given) == 0, do: {:ok, nil}

  defp skill(%{} = given) do
    with {:ok, name} <- text(given[:name], "skill.name", @max_short),
         {:ok, area} <- text(given[:area], "skill.area", @max_short),
         {:ok, channel} <- channel(given[:channel]) do
      if name && area,
        do: {:ok, %{area: area, name: name, channel: channel}},
        else:
          invalid(
            "skill needs area and name: the skill of the library the agent installs (channel stable or beta)"
          )
    end
  end

  defp skill(_value), do: invalid("skill is an object with area, name and channel")

  defp channel(nil), do: {:ok, :stable}
  defp channel(value) when value in @channels, do: {:ok, value}
  defp channel("stable"), do: {:ok, :stable}
  defp channel("beta"), do: {:ok, :beta}
  defp channel(_value), do: invalid("skill.channel is stable or beta")

  defp changed(old, new) do
    if diff(old, new) == [],
      do:
        invalid(
          "Nothing changes: those are the instructions that rule already. Send only what is different"
        ),
      else: :ok
  end

  # ── what each destination needs ────────────────────────────────────────────────────────────

  defp check_profile(fields, profile) do
    case missing(fields, profile) do
      nil -> :ok
      message -> invalid(message)
    end
  end

  defp missing(f, :system) do
    absent = for {field, v} <- [mcp: f[:mcp], tool: f[:tool]], is_nil(v), do: field

    if absent != [],
      do:
        "A pointer to a system needs #{Enum.join(absent, " and ")}: the MCP (name, source) and the tool the agent calls"
  end

  defp missing(f, :external_person) do
    cond do
      is_nil(f[:contact]) ->
        "A pointer to an external person needs contact: the e-mail or channel of the person"

      is_nil(f[:skill]) and is_nil(f[:procedure]) ->
        "A pointer to an external person needs skill or procedure: how the agent reaches them"

      true ->
        nil
    end
  end

  defp missing(f, :external_document) do
    if is_nil(f[:skill]) and is_nil(f[:procedure]),
      do: "A pointer to an external document needs skill or procedure: how the agent reads it"
  end

  defp missing(f, :generic) do
    if is_nil(f[:procedure]),
      do: "A pointer to this entity needs procedure: the steps the agent follows"
  end

  # a member is reached by handoff and a custody document with `custody get`: nothing is needed
  defp missing(_fields, _profile), do: nil

  defp not_pending(revision) do
    {:error,
     DomainError.new(
       :invalid_transition,
       "Pointer revision #{revision.id} is #{revision.state}, not pending"
     )}
  end

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
