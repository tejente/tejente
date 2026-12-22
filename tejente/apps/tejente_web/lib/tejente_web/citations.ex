defmodule TejenteWeb.Citations do
  @moduledoc """
  The citations of a claim on a screen (EV16, EV17), shared by the claim page and the review list:
  document, version, page or pages, the literal excerpt and the download of that version. The excerpt is
  text somebody else wrote: it is shown escaped, never as markup, and a long one is cut until asked.

  `Documents.Application.Citations` decides what the member may see: with nothing to show there is no
  section at all. The download is the custody one, with its signed link and its checks.
  """
  use Phoenix.Component
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Knowledge.Documents.Application.Citations
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Net, SignedLinks}

  # How much of an excerpt, and how many citations, show before asking for the rest.
  @excerpt 600
  @shown 10

  @spec load(Phoenix.LiveView.Socket.t(), String.t()) :: [map()]
  def load(socket, claim_id) do
    case Net.run(socket, :claim_read, &Citations.run/3, %{id: claim_id}) do
      {:ok, %{citations: found}} -> found
      _ -> []
    end
  end

  @doc """
  The download of the version a citation names. The claim is read again first, so nothing is followed
  for a citation the member no longer has. Answers `{:ok, socket}` with the redirect, or `{:gone,
  citations}` with what there is now.
  """
  @spec download(Phoenix.LiveView.Socket.t(), String.t(), map()) ::
          {:ok, Phoenix.LiveView.Socket.t()} | {:gone, [map()]}
  def download(socket, claim_id, %{"document" => document, "version" => version}) do
    found = load(socket, claim_id)

    with true <- Net.can?(socket, :document_read),
         %{version: number} <-
           Enum.find(found, &(&1.document_id == document and to_string(&1.version) == version)) do
      %{network: network, member: member, current_actor: actor} = socket.assigns

      claims = %{
        document_id: document,
        version: number,
        key: "web",
        actor: member.id,
        user_id: Actor.principal_id(actor)
      }

      url = SignedLinks.url(:download, network, claims)
      {:ok, Phoenix.LiveView.redirect(socket, external: url)}
    else
      _ -> {:gone, found}
    end
  end

  attr :citations, :list, required: true

  def section(assigns) do
    rows = assigns.citations |> Enum.zip(places(assigns.citations)) |> Enum.with_index()
    assigns = assign(assigns, first: Enum.take(rows, @shown), rest: Enum.drop(rows, @shown))

    ~H"""
    <section :if={@citations != []} id="citations" class="cj-card">
      <h2 class="cj-card-title">{gettext("Citations")}</h2>
      <.citation :for={{{c, place}, i} <- @first} citation={c} place={place} index={i} />
      <details :if={@rest != []} class="cj-more-citations">
        <summary>
          {ngettext("%{count} more citation", "%{count} more citations", length(@rest))}
        </summary>
        <.citation :for={{{c, place}, i} <- @rest} citation={c} place={place} index={i} />
      </details>
    </section>
    """
  end

  # What tells the controls of one citation from those of another when they are listed without what is
  # around them: its document and page, numbered when two cite the same ones.
  defp places(citations) do
    wheres = Enum.map(citations, &where/1)
    often = Enum.frequencies(wheres)

    wheres
    |> Enum.map_reduce(%{}, fn where, seen ->
      n = Map.get(seen, where, 0) + 1
      place = if often[where] > 1, do: "#{where} (#{n})", else: where
      {place, Map.put(seen, where, n)}
    end)
    |> elem(0)
  end

  defp named(action, place), do: gettext("%{action}: %{where}", action: action, where: place)

  attr :citation, :map, required: true
  attr :place, :string, required: true
  attr :index, :integer, required: true

  defp citation(assigns) do
    assigns = assign(assigns, long: long?(assigns.citation.excerpt))

    ~H"""
    <div class="cj-citation">
      <p class="cj-citation-where">{where(@citation)}</p>
      <blockquote :if={@citation.excerpt} phx-no-format>{preview(@citation.excerpt)}</blockquote>
      <details :if={@long}>
        <summary aria-label={named(gettext("Show the whole excerpt"), @place)}>
          {gettext("Show the whole excerpt")}
        </summary>
        <blockquote phx-no-format>{@citation.excerpt}</blockquote>
      </details>
      <button
        type="button"
        id={"cite-download-#{@index}"}
        class="cj-btn cj-btn-quiet"
        phx-click="download_citation"
        phx-value-document={@citation.document_id}
        phx-value-version={@citation.version}
        aria-label={named(gettext("Download version %{version}", version: @citation.version), @place)}
      >
        {gettext("Download version %{version}", version: @citation.version)}
      </button>
    </div>
    """
  end

  defp where(%{pages: nil} = c),
    do: gettext("%{name}, version %{version}", name: c.name, version: c.version)

  defp where(%{pages: {page, page}} = c),
    do:
      gettext("%{name}, version %{version}, page %{page}",
        name: c.name,
        version: c.version,
        page: page
      )

  defp where(%{pages: {from, to}} = c),
    do:
      gettext("%{name}, version %{version}, pages %{from}-%{to}",
        name: c.name,
        version: c.version,
        from: from,
        to: to
      )

  defp long?(nil), do: false
  defp long?(excerpt), do: String.length(excerpt) > @excerpt

  defp preview(excerpt) do
    if long?(excerpt), do: String.slice(excerpt, 0, @excerpt) <> "…", else: excerpt
  end
end
