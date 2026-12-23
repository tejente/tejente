defmodule TejenteWeb.Test.AuthHelpers do
  @moduledoc "Logs users in and mints API keys through the Accounts use cases."
  import Plug.Conn

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey

  alias Tejente.Accounts.Users.Application.{
    FindActorBySessionToken,
    GrantRole,
    LogIn,
    RegisterUser
  }

  @password "correct horse battery"

  @doc "Registers a user with `roles`; returns `%{id, email, password, token, actor}`."
  def create_user(roles \\ []) do
    id = Ecto.UUID.generate()
    email = "user-#{Ecto.UUID.generate()}@example.com"
    :ok = RegisterUser.run(%{id: id, email: email, password: @password})

    for role <- roles,
        do: :ok = GrantRole.run(%{user_id: id, role: role, actor: Tejente.Shared.Actor.system()})

    {:ok, token} = LogIn.run(%{email: email, password: @password})
    {:ok, actor} = FindActorBySessionToken.run(%{token: token})
    %{id: id, email: email, password: @password, token: token, actor: actor}
  end

  @doc "A browser conn logged in as a new user with `roles`."
  def log_in(conn, roles \\ []) do
    user = create_user(roles)
    {Phoenix.ConnTest.init_test_session(conn, %{"user_token" => user.token}), user}
  end

  @doc """
  A browser conn that opened an invitation link for `email` to a new network: the token waits in the
  session, as registration needs it. Returns `{conn, token}`.
  """
  def invited(conn, email \\ "invitada-#{System.unique_integer([:positive])}@example.com") do
    network = "inv-#{System.unique_integer([:positive])}"
    TejenteWeb.Test.McpHelpers.create_network(network, [])
    admin = create_user()
    TejenteWeb.Test.McpHelpers.add_member(network, admin, "admin", [], true)

    {:ok, %{token: token}} =
      Tejente.Networks.Memberships.Application.CreateInvitation.run(%{
        actor: Tejente.Shared.Actor.user(admin.id, []),
        network: network,
        email: email,
        actor_id: "invitada",
        kind: :person,
        roles: [],
        admin: false
      })

    {Phoenix.ConnTest.init_test_session(conn, %{"invitation_token" => token}), token}
  end

  @doc "A conn with `Authorization: Bearer <key>` of an agent of a new user."
  def with_api_key(conn, permissions, roles \\ [], network \\ "acme"),
    do: conn |> with_api_key_of(create_user(roles), permissions, network)

  @doc "A conn with a new key of `user` (a map from `create_user/1`) in `network`."
  def with_api_key_of(conn, user, permissions, network \\ "acme", admin_of \\ nil) do
    {:ok, %{token: token}} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: "test agent",
        permissions: permissions,
        network: network,
        admin_of: admin_of,
        actor: user.actor
      })

    put_req_header(conn, "authorization", "Bearer " <> token)
  end
end
