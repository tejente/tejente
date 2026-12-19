defmodule Tejente.Accounts.OAuth.Test.BorutaCallbacks do
  @behaviour Boruta.Oauth.Application
  @impl true
  def token_success(_conn, response), do: {:token, response}
  @impl true
  def token_error(_conn, error), do: {:token_error, error}
  @impl true
  def preauthorize_success(_conn, response), do: {:preauthorize, response}
  @impl true
  def preauthorize_error(_conn, error), do: {:preauthorize_error, error}
  @impl true
  def authorize_success(_conn, response), do: {:authorize, response}
  @impl true
  def authorize_error(_conn, error), do: {:authorize_error, error}
  @impl true
  def introspect_success(_conn, response), do: {:introspect, response}
  @impl true
  def introspect_error(_conn, error), do: {:introspect_error, error}
  @impl true
  def revoke_success(_conn), do: :revoked
  @impl true
  def revoke_error(_conn, error), do: {:revoke_error, error}
end

defmodule Tejente.Accounts.OAuth.Test.BorutaSpikeTest do
  use ExUnit.Case, async: false
  import Plug.Test

  alias Boruta.Oauth.ResourceOwner
  alias Tejente.Accounts.OAuth.Test.BorutaCallbacks
  alias Tejente.Accounts.Shared.Infrastructure.Repo

  setup_all do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)

    for t <- ~w(oauth_tokens oauth_clients_scopes oauth_clients oauth_scopes),
        do: Repo.query!("DELETE FROM #{t}")

    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual) end)
  end

  defp verifier, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  defp challenge(v), do: :crypto.hash(:sha256, v) |> Base.url_encode64(padding: false)

  test "OA6 Boruta registers a client, runs code + PKCE, keeps a net:<slug> scope and refreshes" do
    # 1. dynamic registration
    reg =
      Boruta.Openid.register_client(
        conn(:post, "/register"),
        %{"redirect_uris" => ["http://localhost:9999/cb"], "client_name" => "Muse"},
        Tejente.Accounts.OAuth.Test.RegistrationCallbacks
      )

    assert {:registered, _} = reg

    {:ok, client} =
      Boruta.Ecto.Admin.create_client(%{
        name: "Muse",
        redirect_uris: ["http://localhost:9999/cb"],
        pkce: true,
        confidential: false,
        public_refresh_token: true,
        public_revoke: true,
        supported_grant_types: ["authorization_code", "refresh_token"]
      })

    for name <- ["read", "net:red-a"],
        do: {:ok, _} = Boruta.Ecto.Admin.create_scope(%{name: name, public: true})

    v = verifier()
    owner = %ResourceOwner{sub: "user-1", username: "laura@example.com"}

    request = fn extra ->
      conn(
        :get,
        "/authorize",
        %{
          "client_id" => client.id,
          "response_type" => "code",
          "redirect_uri" => "http://localhost:9999/cb",
          "code_challenge" => challenge(v),
          "code_challenge_method" => "S256",
          "scope" => "read net:red-a",
          "state" => "xyz"
        }
        |> Map.merge(extra)
      )
    end

    authorized = Boruta.Oauth.authorize(request.(%{}), owner, BorutaCallbacks)
    assert {:authorize, %{code: code}} = authorized

    exchanged =
      Boruta.Oauth.token(
        conn(:post, "/token", %{
          "grant_type" => "authorization_code",
          "client_id" => client.id,
          "code" => code,
          "redirect_uri" => "http://localhost:9999/cb",
          "code_verifier" => v
        }),
        BorutaCallbacks
      )

    assert {:token, %{access_token: access, refresh_token: refresh}} = exchanged
    assert is_binary(refresh)

    token = Boruta.AccessTokensAdapter.get_by(value: access)

    assert token.scope == "read net:red-a" and token.sub == "user-1" and
             token.client.id == client.id

    # a wrong verifier is refused
    {:authorize, %{code: code2}} = Boruta.Oauth.authorize(request.(%{}), owner, BorutaCallbacks)

    bad =
      Boruta.Oauth.token(
        conn(:post, "/token", %{
          "grant_type" => "authorization_code",
          "client_id" => client.id,
          "code" => code2,
          "redirect_uri" => "http://localhost:9999/cb",
          "code_verifier" => verifier()
        }),
        BorutaCallbacks
      )

    assert {:token_error, _} = bad

    # refresh rotates
    refreshed =
      Boruta.Oauth.token(
        conn(:post, "/token", %{
          "grant_type" => "refresh_token",
          "client_id" => client.id,
          "refresh_token" => refresh
        }),
        BorutaCallbacks
      )

    assert {:token, %{access_token: new_access, refresh_token: new_refresh}} = refreshed
    assert new_access != access and new_refresh != refresh

    # Boruta itself accepts `plain`: the endpoint of the web app refuses every method but S256 (OA6)
    assert {:authorize, _} =
             Boruta.Oauth.authorize(
               request.(%{"code_challenge_method" => "plain"}),
               owner,
               BorutaCallbacks
             )

    # no challenge at all
    nochal =
      Boruta.Oauth.authorize(
        conn(:get, "/authorize", %{
          "client_id" => client.id,
          "response_type" => "code",
          "redirect_uri" => "http://localhost:9999/cb",
          "scope" => "read"
        }),
        owner,
        BorutaCallbacks
      )

    assert {:authorize_error, %{error: :invalid_request}} = nochal
  end
end

defmodule Tejente.Accounts.OAuth.Test.RegistrationCallbacks do
  @behaviour Boruta.Openid.Application
  @impl true
  def client_registered(_conn, client), do: {:registered, client}
  @impl true
  def registration_failure(_conn, changeset), do: {:failure, changeset}
  @impl true
  def userinfo_fetched(_c, _r), do: :ok
  @impl true
  def unauthorized(_c, _e), do: :unauthorized
  @impl true
  def jwk_list(_c, _k), do: :ok
end
