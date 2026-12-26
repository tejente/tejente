defmodule TejenteWeb.SignedLinks do
  @moduledoc """
  Short-lived links to this server for the bytes of a document (ADR-043): an upload (used once, 30
  minutes) or a download (15 minutes), both set by the installation (`TEJENTE_UPLOAD_LINK_SECONDS`,
  `TEJENTE_DOWNLOAD_LINK_SECONDS`, ADR-091); the parts of a large file (`:chunked`, 2 hours,
  `TEJENTE_CHUNKED_LINK_SECONDS`, ADR-092); and for a picture drawn when it is opened (ADR-090, 5
  minutes). The token is signed with the endpoint's secret and names the network, the person and
  what may be done; access is checked again when it is used.
  """
  alias TejenteWeb.{Endpoint, Mail}

  @diagram_age 300
  @paths %{upload: "uploads", chunked: "uploads", download: "downloads", diagram: "diagrams"}

  @doc "How long a link of `kind` lasts, in seconds."
  def age(:upload), do: configured(:upload_seconds, 1800)
  def age(:chunked), do: configured(:chunked_seconds, 7200)
  def age(:download), do: configured(:download_seconds, 900)
  def age(:diagram), do: @diagram_age

  defp configured(key, default),
    do: :tejente_web |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)

  @spec url(:upload | :chunked | :download | :diagram, String.t(), map()) :: String.t()
  def url(kind, network, claims) do
    token = Phoenix.Token.sign(Endpoint, salt(kind), Map.put(claims, :network, network))
    base() <> "/n/#{network}/#{@paths[kind]}/#{token}"
  end

  @spec verify(:upload | :chunked | :download | :diagram, String.t()) ::
          {:ok, map()} | {:error, atom()}
  def verify(kind, token),
    do: Phoenix.Token.verify(Endpoint, salt(kind), token, max_age: age(kind))

  defp salt(kind), do: "custody #{kind}"

  @doc "The public address of this server, without a trailing slash: the base of the links it hands out."
  @spec base() :: String.t()
  def base, do: if(Mail.public_url() == "", do: Endpoint.url(), else: Mail.public_url())
end
