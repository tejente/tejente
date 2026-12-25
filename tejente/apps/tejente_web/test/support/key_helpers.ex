defmodule TejenteWeb.Test.KeyHelpers do
  @moduledoc "API keys whose user and id the test keeps, to cut them off as the accounts screens do (MC36)."
  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, RevokeApiKey}
  alias Tejente.Accounts.Shared.Infrastructure.Repo
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers}

  @doc "A new person who is the member `actor_id` of `network`."
  def person(network, actor_id) do
    user = AuthHelpers.create_user()
    McpHelpers.add_member(network, user, actor_id)
    user
  end

  @doc "A new key of `user` in `network`: `%{id:, token:, user:}`."
  def new_key(user, network, permissions \\ McpHelpers.member_permissions()) do
    id = Ecto.UUID.generate()

    {:ok, %{token: token}} =
      CreateApiKey.run(%{
        id: id,
        name: "webhook agent",
        permissions: permissions,
        network: network,
        actor: user.actor
      })

    %{id: id, token: token, user: user}
  end

  def revoke(%{id: id, user: user}), do: :ok = RevokeApiKey.run(%{id: id, actor: user.actor})

  def expire(%{id: id}),
    do:
      Repo.query!(
        "UPDATE accounts.api_keys SET expires_at = now() - interval '1 second' WHERE id = $1",
        [Ecto.UUID.dump!(id)]
      )

  def take_away(%{id: id}, permission),
    do:
      Repo.query!(
        "UPDATE accounts.api_keys SET permissions = array_remove(permissions, $2) WHERE id = $1",
        [Ecto.UUID.dump!(id), permission]
      )
end
