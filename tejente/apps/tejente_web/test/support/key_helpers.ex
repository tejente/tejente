defmodule TejenteWeb.Test.KeyHelpers do
  @moduledoc "API keys whose user and id the test keeps, to cut them off as the accounts screens do (MC36)."
  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, RevokeApiKey}
  alias Tejente.Accounts.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Shared.Infrastructure.Repo, as: Subscriptions
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers}

  @gate 36_036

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

  @doc """
  The first `operation` on the webhook subscriptions whose SQL contains `part` waits, before it touches a row,
  until `release/1`: a lock of the database, so nothing depends on how long anything takes.
  """
  def gate(operation, part) do
    test = self()

    holder =
      spawn(fn ->
        Subscriptions.transaction(
          fn ->
            Subscriptions.query!("SELECT pg_advisory_xact_lock(#{@gate})")
            send(test, :gate_closed)

            receive do
              :open -> :ok
            end
          end,
          timeout: :infinity
        )
      end)

    receive do
      :gate_closed -> :ok
    end

    ExUnit.Callbacks.on_exit(fn ->
      release(holder)
      Subscriptions.query!("DROP TRIGGER IF EXISTS test_gate ON knowledge.event_subscriptions")
      Subscriptions.query!("DROP FUNCTION IF EXISTS knowledge.test_gate()")
      Subscriptions.query!("DROP SEQUENCE IF EXISTS knowledge.test_gated")
    end)

    Subscriptions.query!("CREATE SEQUENCE knowledge.test_gated")

    Subscriptions.query!("""
    CREATE FUNCTION knowledge.test_gate() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF position($q$#{part}$q$ in current_query()) > 0 AND nextval('knowledge.test_gated') = 1
      THEN PERFORM pg_advisory_xact_lock(#{@gate}); END IF;
      RETURN NULL;
    END $$
    """)

    Subscriptions.query!("""
    CREATE TRIGGER test_gate BEFORE #{operation} ON knowledge.event_subscriptions
    FOR EACH STATEMENT EXECUTE FUNCTION knowledge.test_gate()
    """)

    holder
  end

  @doc "Waits until the statement of `gate/2` is at it."
  def wait_at_gate,
    do:
      wait(fn ->
        Subscriptions.query!("SELECT is_called FROM knowledge.test_gated").rows == [[true]]
      end)

  def release(holder), do: send(holder, :open)

  @doc "Waits until `fun` is true, for up to 10 s."
  def wait(fun, left \\ 500) do
    cond do
      fun.() ->
        :ok

      left == 0 ->
        ExUnit.Assertions.flunk("never happened")

      true ->
        Process.sleep(20)
        wait(fun, left - 1)
    end
  end
end
