defmodule Tejente.Knowledge.Entities.Domain.Entity do
  @moduledoc """
  A light entity (EN2–EN7, ADR-060): a client, a project, a system, a person or a document that knowledge
  hangs on. It lives in one area, has a type the owner of the area declared, a name, aliases, an optional
  external identifier and, by the kind of its type, a few fields more. It keeps the minimum to identify the
  thing and never personal or changing data. Pure.

  Kinds (of the type): `generic` has nothing more; `system` has `webhook_url` and `trusted` (false by
  default); `person` has `person_kind` (`member` with `member_id`, or `external`) and no contact data;
  `document` has `document_kind` (`custody` with `document_id`, or `external`).

  `trusted` and `webhook_url` change only when the caller may (`trust: true`, the permission
  `knowledge.entity.trust`). A new `type`, a new `webhook_url` or a kind that is not `system` turn `trusted`
  back to `false` until it is declared again (EN6). Without the permission neither a new type nor a merge makes
  a system lose its address (EN34). `history` entries are `%{at, by, kind, detail, reason}`.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :area, :type, :kind, :name, :author, :created_at]
  defstruct [
    :id,
    :area,
    :type,
    :kind,
    :name,
    :external_id,
    :responsible,
    :webhook_url,
    :person_kind,
    :member_id,
    :document_kind,
    :document_id,
    :author,
    :created_at,
    :updated_at,
    :merged_into,
    :merged_at,
    trusted: false,
    aliases: [],
    history: []
  ]

  @type t :: %__MODULE__{}

  @max_text 200
  @max_aliases 10
  @max_url 2000
  @max_reason 1000
  @min_stem 3
  @min_similar 4
  @person_kinds [:member, :external]
  @document_kinds [:custody, :external]
  @class_fields [:webhook_url, :trusted, :person_kind, :member_id, :document_kind, :document_id]
  @by_kind %{
    generic: [],
    system: [:webhook_url, :trusted],
    person: [:person_kind, :member_id],
    document: [:document_kind, :document_id]
  }
  @plain_fields [:name, :aliases, :external_id, :responsible]
  @trust_message "trusted and webhook_url need the permission knowledge.entity.trust: an agent cannot change them, an administrator of the network does it on the web"
  @retype_message "that type is not a system and would lose the webhook_url, which needs the permission knowledge.entity.trust: an agent cannot do it; ask an administrator of the network to empty the address on the web, and change the type then"
  @merge_message "merging would lose the webhook_url of the absorbed system, which needs the permission knowledge.entity.trust: an agent cannot do it; ask an administrator of the network to give both the same address, or to empty the one that is lost, on the web, and merge then"

  def max_text, do: @max_text
  def max_aliases, do: @max_aliases
  def max_reason, do: @max_reason
  def person_kinds, do: @person_kinds
  def document_kinds, do: @document_kinds

  @doc "The text as words: lowercase, no accents, no punctuation, single spaces. The same fold for names and queries."
  @spec fold(term()) :: String.t()
  def fold(text) do
    text
    |> to_string()
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^[:alnum:]]+/u, " ")
    |> String.trim()
  end

  @doc """
  The folded words that call the entity: its name, its aliases and its external identifier. What the search
  notice and the node lookup are matched by. A merged entity is called nothing: it is a redirection.
  """
  @spec names(t()) :: [String.t()]
  def names(%__MODULE__{merged_into: into}) when not is_nil(into), do: []

  def names(%__MODULE__{} = entity) do
    [entity.name | entity.aliases]
    |> Kernel.++(List.wrap(entity.external_id))
    |> Enum.map(&fold/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  @doc "Whether the entity is a redirection to the one it was merged into."
  @spec merged?(t()) :: boolean()
  def merged?(%__MODULE__{merged_into: into}), do: not is_nil(into)

  @doc """
  Whether the entity is, deterministically, the same thing as one called by `texts` (names and aliases):
  some name of each side is covered by the other, word by word. A word covers another when they are equal or
  one starts the other (at least 3 letters: «hosp» covers «hospital»); the shorter name must be covered whole
  and be 4 letters long or more, so «La Fe» is inside «Hospital La Fe» and «La» is inside nothing.
  """
  @spec similar?(t(), [String.t()]) :: boolean()
  def similar?(%__MODULE__{} = entity, texts) do
    mine = Enum.map([entity.name | entity.aliases], &words/1)
    theirs = Enum.map(texts, &words/1)
    Enum.any?(for(a <- mine, b <- theirs, do: covered?(a, b)))
  end

  defp words(text), do: text |> fold() |> String.split(" ", trim: true)

  defp covered?(a, b) do
    {small, large} = if length(a) <= length(b), do: {a, b}, else: {b, a}
    small != [] and String.length(Enum.join(small)) >= @min_similar and all_in?(small, large)
  end

  defp all_in?([], _large), do: true

  defp all_in?([word | rest], large) do
    case Enum.find_index(large, &same_word?(word, &1)) do
      nil -> false
      at -> all_in?(rest, List.delete_at(large, at))
    end
  end

  defp same_word?(a, b) do
    a == b or
      (min(String.length(a), String.length(b)) >= @min_stem and
         (String.starts_with?(a, b) or String.starts_with?(b, a)))
  end

  @doc "Whether `query` (already folded) is the folded name or one of the aliases, or all the words are in them."
  @spec called?(t(), String.t()) :: boolean()
  def called?(%__MODULE__{} = entity, folded),
    do: folded in [fold(entity.name) | Enum.map(entity.aliases, &fold/1)]

  @doc "Every folded word of `words` is in the name, an alias or the external identifier."
  @spec words?(t(), [String.t()]) :: boolean()
  def words?(%__MODULE__{} = entity, words) do
    haystack = fold(Enum.join([entity.name | entity.aliases] ++ [entity.external_id || ""], " "))
    Enum.all?(words, &String.contains?(haystack, &1))
  end

  # ── create ─────────────────────────────────────────────────────────────────────────────────

  @doc """
  A new entity. `attrs`: `id`, `area`, `type` (its name), `kind` (of the type), `name`, `aliases`,
  `external_id`, `responsible`, the fields of its kind, `author`, `at`, `reason` and `trust` (whether the caller
  may set `trusted` and `webhook_url`).
  """
  @spec create(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def create(attrs) do
    with {:ok, plain} <- plain(attrs),
         {:ok, class} <- class(attrs.kind, class_values(attrs)),
         :ok <- trust_for_create(attrs[:trust] == true, class),
         {:ok, reason} <- reason(attrs[:reason]) do
      at = attrs.at

      {:ok,
       struct!(
         __MODULE__,
         Map.merge(
           %{
             id: attrs.id,
             area: attrs.area,
             type: attrs.type,
             kind: attrs.kind,
             author: attrs.author,
             created_at: at,
             updated_at: at,
             history: [entry(at, attrs.author, :created, %{type: attrs.type}, reason)]
           },
           Map.merge(plain, class)
         )
       )}
    end
  end

  # ── edit ───────────────────────────────────────────────────────────────────────────────────

  @doc """
  Changes an entity. `changes` may carry `name`, `aliases`, `external_id`, `responsible`, `type` (with
  `kind`, the kind of the new type), `webhook_url`, `trusted`, `person_kind`, `member_id`, `document_kind` and
  `document_id`; `ctx`: `by`, `at`, `reason`, `trust`. Returns the entity and what changed (nothing changed,
  nothing written), with one history entry that says what, by whom and why.
  """
  @spec edit(t(), map(), map()) :: {:ok, {t(), [atom()]}} | {:error, DomainError.t()}
  def edit(%__MODULE__{} = entity, changes, %{by: _by, at: _at} = ctx) do
    kind = Map.get(changes, :kind, entity.kind)
    type = Map.get(changes, :type, entity.type)
    retyped? = type != entity.type

    with {:ok, plain} <- plain(Map.merge(Map.take(entity, @plain_fields), changes)),
         {:ok, class} <- class(kind, merged_class(entity, changes, kind)),
         class = settle_trust(entity, changes, class, kind, retyped?),
         :ok <- trust_for_edit(ctx[:trust] == true, entity, changes, class, retyped?),
         {:ok, reason} <- reason(ctx[:reason]) do
      updated = struct!(%{clear(entity) | type: type, kind: kind}, Map.merge(plain, class))
      {:ok, written(entity, updated, changes, ctx, reason)}
    end
  end

  # Nothing changed, nothing written; otherwise one history entry says what, by whom and why.
  defp written(entity, updated, changes, %{by: by, at: at}, reason) do
    case changed(entity, updated) do
      [] ->
        {entity, []}

      changed ->
        detail = %{fields: changed, changes: diff(entity, updated, changed)}
        revoked? = entity.trusted and not updated.trusted and not Map.has_key?(changes, :trusted)
        detail = if revoked?, do: Map.put(detail, :trust_revoked, true), else: detail
        history = entity.history ++ [entry(at, by, :edited, detail, reason)]
        {%{updated | updated_at: at, history: history}, changed}
    end
  end

  # The fields of a kind are written whole every time: those of the old kind do not stay behind.
  defp clear(entity),
    do: %{
      entity
      | webhook_url: nil,
        trusted: false,
        person_kind: nil,
        member_id: nil,
        document_kind: nil,
        document_id: nil
    }

  # What the kind keeps, from what the entity has now plus what the caller sends. A new kind starts clean.
  defp merged_class(entity, changes, kind) do
    base = if kind == entity.kind, do: Map.take(entity, @class_fields), else: %{}
    given = Map.take(changes, @class_fields)

    # saying the person is now external, or the document is, drops the id it had unless it is given again
    base
    |> drop_when(given, :person_kind, :member_id)
    |> drop_when(given, :document_kind, :document_id)
    |> Map.merge(given)
  end

  defp drop_when(base, given, kind_field, id_field) do
    if Map.has_key?(given, kind_field) and Map.get(base, kind_field) != Map.get(given, kind_field),
      do: Map.delete(base, id_field),
      else: base
  end

  # EN6: a new type, a new address or a kind that is not `system` switch `trusted` off, unless the caller says it.
  defp settle_trust(_entity, _changes, class, kind, _retyped?) when kind != :system,
    do: Map.put(class, :trusted, false)

  defp settle_trust(entity, changes, class, :system, retyped?) do
    url_changed? = Map.get(class, :webhook_url) != entity.webhook_url

    trusted =
      cond do
        Map.has_key?(changes, :trusted) -> Map.get(class, :trusted, false)
        retyped? or url_changed? -> false
        true -> Map.get(class, :trusted, entity.trusted)
      end

    Map.put(class, :trusted, trusted)
  end

  defp trust_for_create(true, _class), do: :ok

  defp trust_for_create(false, class) do
    if Map.get(class, :webhook_url) != nil or Map.get(class, :trusted, false),
      do: forbidden(@trust_message),
      else: :ok
  end

  # Switching `trusted` off because the type changed needs no permission; another address, or none, always does,
  # also when a kind that is not `system` drops it without the caller saying so (EN34).
  defp trust_for_edit(true, _entity, _changes, _class, _retyped?), do: :ok

  defp trust_for_edit(false, entity, changes, class, retyped?) do
    url_changed? = Map.get(class, :webhook_url) != entity.webhook_url

    cond do
      url_changed? and not Map.has_key?(changes, :webhook_url) -> forbidden(@retype_message)
      url_changed? or asked_trust?(entity, changes, class, retyped?) -> forbidden(@trust_message)
      true -> :ok
    end
  end

  # Keeping `trusted: true` through a new type is declaring it again: only the administrator.
  defp asked_trust?(entity, changes, class, retyped?) do
    trusted = Map.get(class, :trusted)

    Map.has_key?(changes, :trusted) and
      (trusted != entity.trusted or (trusted == true and retyped?))
  end

  defp forbidden(message), do: {:error, DomainError.new(:forbidden, message)}

  defp changed(old, new) do
    fields = [:type, :name, :aliases, :external_id, :responsible] ++ @class_fields
    for f <- fields, Map.get(old, f) != Map.get(new, f), do: f
  end

  # What changed, for the history. The address of a system may carry a secret: it is said to have changed, never shown.
  defp diff(old, new, fields) do
    for f <- fields, into: %{} do
      if f == :webhook_url,
        do: {f, %{changed: true}},
        else: {f, %{from: Map.get(old, f), to: Map.get(new, f)}}
    end
  end

  @doc """
  The entity with one more history entry that says what happened (`kind`, e.g. `:linked`), by whom, when and
  why. `detail` carries ids and kinds, never the text of what the entity hangs on.
  """
  @spec record(t(), atom(), map(), map()) :: t()
  def record(%__MODULE__{} = entity, kind, detail, %{by: by, at: at} = ctx) do
    %{
      entity
      | updated_at: at,
        history: entity.history ++ [entry(at, by, kind, detail, ctx[:reason])]
    }
  end

  # ── merge ──────────────────────────────────────────────────────────────────────────────────

  @doc """
  Merges `from` into `into` (SPRINT-022): the survivor wins the aliases of the absorbed one and its name, keeps
  its own external identifier or takes the absorbed one's when it has none, and its history cites the merge
  after the history of both; the absorbed one stays as a redirection (`merged_into`) with no identifier.
  Both must be of the same area and type, and neither merged already. `ctx`: `by`, `at`, `reason` (required)
  and `trust`: without it a merge that would lose the address of the absorbed one is refused (EN34).
  The history says nothing of the links that moved: what a reader may not see leaves no count behind. Returns `{into, from}`.
  """
  @spec merge(t(), t(), map()) :: {:ok, {t(), t()}} | {:error, DomainError.t()}
  def merge(%__MODULE__{} = into, %__MODULE__{} = from, %{by: by, at: at} = ctx) do
    with {:ok, reason} <- reason(ctx[:reason]),
         :ok <- merge_reason(reason),
         :ok <- mergeable(into, from),
         :ok <- trust_for_merge(ctx[:trust] == true, into, from),
         {:ok, aliases} <- merged_aliases(into, from) do
      external_id = into.external_id || from.external_id
      added = aliases -- into.aliases

      detail = %{
        absorbed: from.id,
        absorbed_name: from.name,
        aliases_added: added,
        external_id_adopted: is_nil(into.external_id) and not is_nil(from.external_id)
      }

      absorbed_history = Enum.map(from.history, &Map.put(&1, :entity, from.id))
      history = into.history ++ absorbed_history ++ [entry(at, by, :merged, detail, reason)]

      survivor = %{
        into
        | aliases: aliases,
          external_id: external_id,
          history: history,
          updated_at: at
      }

      detail_into = %{into: into.id, into_name: into.name}

      absorbed = %{
        from
        | merged_into: into.id,
          merged_at: at,
          external_id: nil,
          updated_at: at,
          history: from.history ++ [entry(at, by, :merged_into, detail_into, reason)]
      }

      {:ok, {survivor, absorbed}}
    end
  end

  defp merge_reason(nil),
    do: invalid("reason is required to merge: say why they are the same thing")

  defp merge_reason(_reason), do: :ok

  defp mergeable(into, from) do
    cond do
      into.id == from.id -> invalid("an entity cannot be merged into itself")
      merged?(into) or merged?(from) -> merged_again()
      into.area != from.area or into.type != from.type -> mismatch(into, from)
      true -> same_identifier(into, from)
    end
  end

  # The survivor keeps its own address, so the one of the absorbed is lost unless it is the same.
  defp trust_for_merge(true, _into, _from), do: :ok
  defp trust_for_merge(false, _into, %{webhook_url: nil}), do: :ok
  defp trust_for_merge(false, %{webhook_url: url}, %{webhook_url: url}), do: :ok

  defp trust_for_merge(false, _into, _from), do: forbidden(@merge_message)

  defp merged_again,
    do:
      {:error,
       DomainError.new(:entity_merged, "an entity that was merged already cannot be merged again")}

  defp mismatch(into, from),
    do:
      {:error,
       DomainError.new(
         :invalid_merge,
         "only entities of the same area and type are merged (#{into.area}/#{into.type} and #{from.area}/#{from.type})"
       )}

  defp same_identifier(into, from) do
    if into.external_id && from.external_id && into.external_id != from.external_id,
      do:
        {:error,
         DomainError.new(
           :external_id_conflict,
           ~s|they have different external identifiers ("#{into.external_id}" and "#{from.external_id}"): they are not the same thing|
         )},
      else: :ok
  end

  defp merged_aliases(into, from) do
    folded_name = fold(into.name)

    aliases =
      (into.aliases ++ [from.name | from.aliases])
      |> Enum.uniq_by(&fold/1)
      |> Enum.reject(&(fold(&1) == folded_name))

    if length(aliases) > @max_aliases,
      do:
        invalid(
          "merging would leave #{length(aliases)} aliases and an entity has at most #{@max_aliases}: drop some with update first"
        ),
      else: {:ok, aliases}
  end

  # ── fields ─────────────────────────────────────────────────────────────────────────────────

  defp plain(attrs) do
    with {:ok, name} <- required_text(attrs[:name], "name"),
         {:ok, aliases} <- aliases(attrs[:aliases], name),
         {:ok, external_id} <- optional_text(attrs[:external_id], "external_id"),
         {:ok, responsible} <- optional_text(attrs[:responsible], "responsible") do
      {:ok, %{name: name, aliases: aliases, external_id: external_id, responsible: responsible}}
    end
  end

  defp class_values(attrs), do: Map.take(attrs, @class_fields)

  # The fields the kind keeps, checked; one that does not belong to the kind is refused, naming it.
  defp class(kind, values) do
    allowed = Map.fetch!(@by_kind, kind)

    case Enum.find(@class_fields -- allowed, &present?(Map.get(values, &1))) do
      nil -> class_of(kind, values)
      field -> invalid("#{field} does not apply to a #{kind} type")
    end
  end

  defp present?(nil), do: false
  defp present?(false), do: false
  defp present?(_other), do: true

  defp class_of(:generic, _values), do: {:ok, %{}}

  defp class_of(:system, values) do
    with {:ok, url} <- url(values[:webhook_url]),
         {:ok, trusted} <- flag(values[:trusted]) do
      {:ok, %{webhook_url: url, trusted: trusted}}
    end
  end

  defp class_of(:person, values) do
    with {:ok, person_kind} <- one_of(values[:person_kind], @person_kinds, "person_kind"),
         {:ok, member_id} <- id_for(person_kind, :member, values[:member_id], "member_id") do
      {:ok, %{person_kind: person_kind, member_id: member_id}}
    end
  end

  defp class_of(:document, values) do
    with {:ok, document_kind} <- one_of(values[:document_kind], @document_kinds, "document_kind"),
         {:ok, document_id} <-
           id_for(document_kind, :custody, values[:document_id], "document_id") do
      {:ok, %{document_kind: document_kind, document_id: document_id}}
    end
  end

  defp one_of(value, allowed, field) do
    if value in allowed,
      do: {:ok, value},
      else: invalid("#{field} is #{Enum.join(allowed, " or ")}")
  end

  # `member` and `custody` point at something and need its id; `external` has none.
  defp id_for(kind, needs, value, field) do
    cond do
      kind == needs ->
        case optional_text(value, field) do
          {:ok, nil} -> invalid("#{field} is required when it is #{needs}")
          other -> other
        end

      present?(value) ->
        invalid("#{field} only applies when it is #{needs}")

      true ->
        {:ok, nil}
    end
  end

  defp flag(nil), do: {:ok, false}
  defp flag(value) when is_boolean(value), do: {:ok, value}
  defp flag(_value), do: invalid("trusted is true or false")

  defp url(nil), do: {:ok, nil}

  defp url(value) do
    text = String.trim(to_string(value))

    case URI.parse(text) do
      _ when text == "" ->
        {:ok, nil}

      _ when byte_size(text) > @max_url ->
        invalid("webhook_url has at most #{@max_url} characters")

      %URI{scheme: scheme, host: host}
      when scheme in ["http", "https"] and host not in [nil, ""] ->
        {:ok, text}

      _ ->
        invalid("webhook_url is an http or https address")
    end
  end

  defp required_text(value, field) do
    case optional_text(value, field) do
      {:ok, nil} -> invalid("#{field} is required")
      other -> other
    end
  end

  defp optional_text(value, field) do
    text = String.trim(to_string(value || ""))

    cond do
      String.length(text) > @max_text -> invalid("#{field} has at most #{@max_text} characters")
      text == "" -> {:ok, nil}
      true -> {:ok, text}
    end
  end

  defp aliases(value, name) do
    list = List.wrap(value)

    with {:ok, texts} <- texts(list) do
      folded_name = fold(name)

      texts =
        texts
        |> Enum.uniq_by(&fold/1)
        |> Enum.reject(&(fold(&1) == folded_name))

      if length(texts) > @max_aliases,
        do: invalid("aliases has at most #{@max_aliases} entries"),
        else: {:ok, texts}
    end
  end

  defp texts(list) do
    Enum.reduce_while(list, {:ok, []}, fn item, {:ok, acc} ->
      case optional_text(item, "aliases") do
        {:ok, nil} -> {:cont, {:ok, acc}}
        {:ok, text} -> {:cont, {:ok, acc ++ [text]}}
        error -> {:halt, error}
      end
    end)
  end

  defp reason(nil), do: {:ok, nil}

  defp reason(value) do
    text = String.trim(to_string(value))

    cond do
      text == "" -> {:ok, nil}
      String.length(text) > @max_reason -> invalid("reason has at most #{@max_reason} characters")
      true -> {:ok, text}
    end
  end

  defp entry(at, by, kind, detail, reason),
    do: %{at: at, by: by, kind: kind, detail: detail, reason: reason}

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
