defmodule TejenteWeb.OAuth.Pilot do
  @moduledoc """
  The pilot switch of the OAuth door (O10, request 12): the networks that accept OAuth tokens. With none
  listed, the endpoints answer `404` and nothing about the existing API keys changes.

      config :tejente_web, TejenteWeb.OAuth, enabled_networks: ["red-de-pruebas"]
      config :tejente_web, TejenteWeb.OAuth, enabled_networks: :all   # TEJENTE_OAUTH_NETWORKS=*

  `:all` opens the door of every network: the metadata and the token are for the slug the address names,
  and who may connect is still decided by being a member of that network.

  Also the addresses of the server (`issuer`, the `resource` of each network) and the scopes it offers.
  """
  @scopes ~w(read full write decide admin)

  @doc "The networks that accept OAuth."
  @spec enabled_networks() :: [String.t()] | :all
  def enabled_networks,
    do:
      Application.get_env(:tejente_web, TejenteWeb.OAuth, [])[
        :enabled_networks
      ] || []

  @slug ~r/^[a-z0-9][a-z0-9-]*$/

  @spec enabled?(String.t() | nil) :: boolean()
  def enabled?(network) do
    case enabled_networks() do
      :all -> is_binary(network) and Regex.match?(@slug, network)
      list -> network in list
    end
  end

  @spec any_enabled?() :: boolean()
  def any_enabled?, do: enabled_networks() != []

  @doc "The scopes an agent may ask for: the presets of the API key screen."
  @spec scopes() :: [String.t()]
  def scopes, do: @scopes

  @doc "The base of every address of this server, without a trailing slash."
  @spec issuer() :: String.t()
  def issuer, do: TejenteWeb.Endpoint.url() |> String.trim_trailing("/")

  @doc "The MCP of a network, which is the `resource` a token is for (RFC 8707)."
  @spec resource(String.t()) :: String.t()
  def resource(network), do: "#{issuer()}/n/#{network}/mcp"

  @doc "The network a `resource` names, when it is one of the pilot."
  @spec network_of(String.t() | nil) :: {:ok, String.t()} | :error
  def network_of(resource) when is_binary(resource) do
    prefix = issuer() <> "/n/"
    clean = String.trim_trailing(resource, "/")

    with true <- String.starts_with?(clean, prefix) and String.ends_with?(clean, "/mcp"),
         network = clean |> String.replace_prefix(prefix, "") |> String.replace_suffix("/mcp", ""),
         true <- enabled?(network) do
      {:ok, network}
    else
      _ -> :error
    end
  end

  def network_of(_resource), do: :error

  @doc "The scope that binds a token to a network (O4)."
  @spec net_scope(String.t()) :: String.t()
  def net_scope(network), do: "net:" <> network
end
