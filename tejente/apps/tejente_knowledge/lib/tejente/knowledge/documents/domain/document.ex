defmodule Tejente.Knowledge.Documents.Domain.Document do
  @moduledoc """
  A file kept and shared as it is (ADR-043): never read, never searched. It holds immutable
  versions, who may see it and who downloaded it. Pure.

  `restricted` is set once somebody is named and never goes back by itself: letting a share end,
  or removing every recipient, must not open the document to the whole area.

  A `viewer` is `%{id, roles, sees_area?, owner?, now}`. What reads who sees a document, and whether it is
  pending, also reads a `DocumentRow`.
  """
  @enforce_keys [:id, :area, :title, :depositor]
  defstruct [
    :id,
    :area,
    :title,
    :depositor,
    :retain_until,
    :retired_by,
    :retired_at,
    :description,
    tags: [],
    share_with: [],
    restricted: false,
    versions: [],
    downloads: [],
    status: :active
  ]

  @type t :: %__MODULE__{}
  @type version :: %{
          number: pos_integer(),
          sha256: String.t(),
          size: non_neg_integer(),
          media_type: String.t(),
          name: String.t(),
          vault_ref: String.t(),
          by: String.t(),
          key: String.t(),
          at: DateTime.t(),
          link: boolean()
        }

  # The record says who fetched it lately, not every read for ever.
  @max_downloads 500

  @spec latest(t()) :: version() | nil
  def latest(%{versions: versions}), do: List.last(versions)

  @doc "Version `number`, or the latest when it is nil."
  @spec version(t(), pos_integer() | nil) :: version() | nil
  def version(document, nil), do: latest(document)
  def version(%__MODULE__{versions: v}, number), do: Enum.find(v, &(&1.number == number))

  @doc """
  Whether a version is a link (ADR-094): only the `url` form marks it, never a file or its media type. Versions
  stored before links existed have no mark and are files.
  """
  @spec link?(map()) :: boolean()
  def link?(version), do: Map.get(version, :link, false) == true

  @doc "Adds a version; the same content, of the same kind, as the latest one is that version again."
  @spec add_version(t(), map()) :: {t(), version(), boolean()}
  def add_version(%__MODULE__{} = document, attrs) do
    case latest(document) do
      %{sha256: sha} = current when sha == attrs.sha256 ->
        if link?(current) == link?(attrs),
          do: {document, current, true},
          else: append(document, current, attrs)

      current ->
        append(document, current, attrs)
    end
  end

  defp append(%__MODULE__{versions: versions} = document, current, attrs) do
    version = Map.put(attrs, :number, if(current, do: current.number + 1, else: 1))
    {%{document | versions: versions ++ [version]}, version, false}
  end

  @doc "Adds or replaces the recipients of `entries` (`%{to, until, outside?}`)."
  @spec share(t(), [map()]) :: t()
  def share(document, []), do: document

  def share(%__MODULE__{share_with: current} = document, entries) do
    named = Enum.map(entries, & &1.to)

    %{
      document
      | share_with: Enum.reject(current, &(&1.to in named)) ++ entries,
        restricted: true
    }
  end

  @spec unshare(t(), [String.t()]) :: t()
  def unshare(%__MODULE__{share_with: current} = document, recipients),
    do: %{document | share_with: Enum.reject(current, &(&1.to in recipients))}

  @doc "Whether the viewer may see and download it (CU2)."
  @spec visible?(t(), map()) :: boolean()
  def visible?(%{status: :retired}, _viewer), do: false

  def visible?(document, %{sees_area?: false} = viewer),
    do: Enum.any?(current_shares(document, viewer.now), &(&1.outside? and named?(&1, viewer)))

  def visible?(%{restricted: false}, _viewer), do: true

  def visible?(document, viewer),
    do: viewer.owner? or document.depositor == viewer.id or addressed_to?(document, viewer)

  @doc "Whether the viewer is named, themselves or by a role (CU11)."
  @spec addressed_to?(t(), map()) :: boolean()
  def addressed_to?(document, viewer),
    do: Enum.any?(current_shares(document, viewer.now), &named?(&1, viewer))

  @doc "The next instant at which a share of the document lapses, or nil."
  @spec next_share_end(t(), DateTime.t()) :: DateTime.t() | nil
  def next_share_end(%{share_with: _} = document, now) do
    document
    |> current_shares(now)
    |> Enum.map(& &1.until)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(DateTime, fn -> nil end)
  end

  @doc "Who may share, retire and add versions."
  @spec manages?(t(), map()) :: boolean()
  def manages?(%__MODULE__{depositor: depositor}, viewer),
    do: viewer.owner? or depositor == viewer.id

  @doc """
  Addressed to the viewer and not yet downloaded or deposited with this key (CU15, AU13).
  `key` is `%{id, name}`; records made before keys had an id are compared by name.
  """
  @spec pending?(t(), map(), map()) :: boolean()
  def pending?(document, viewer, key) do
    version = latest(document)

    visible?(document, viewer) and addressed_to?(document, viewer) and
      not (version.by == viewer.id and same_key?(version, key)) and
      not Enum.any?(
        document.downloads,
        &(&1.actor == viewer.id and same_key?(&1, key) and &1.version == version.number)
      )
  end

  defp same_key?(%{key_id: id}, key) when is_binary(id), do: id == key.id
  defp same_key?(record, key), do: record.key == key.name

  @spec downloaded(t(), map()) :: t()
  def downloaded(%__MODULE__{downloads: downloads} = document, download),
    do: %{document | downloads: Enum.take(downloads ++ [download], -@max_downloads)}

  @spec retire(t(), String.t(), DateTime.t()) :: t()
  def retire(document, by, at),
    do: %{document | status: :retired, retired_by: by, retired_at: at}

  defp current_shares(%{share_with: entries}, now),
    do: Enum.filter(entries, &(&1.until == nil or DateTime.compare(&1.until, now) == :gt))

  defp named?(%{to: to}, viewer), do: to == viewer.id or to in viewer.roles
end
