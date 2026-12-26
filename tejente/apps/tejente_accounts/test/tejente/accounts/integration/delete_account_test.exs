defmodule Tejente.Accounts.Integration.DeleteAccountTest do
  @moduledoc "OR15 on the real tables: nothing of the account is left, and nothing of anybody else goes."
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Accounts.OAuth.{EctoRepository, RecordConnection}
  alias Tejente.Accounts.Test.Mothers

  alias Tejente.Accounts.Users.Application.{
    DeleteAccount,
    LogIn,
    RegisterUser,
    RequestEmailCode,
    RequestLoginCode,
    RequestPasswordRecovery
  }

  alias Tejente.Shared.Actor

  defp deps do
    :tejente_accounts
    |> Tejente.Shared.Deps.fetch(Tejente.Accounts.Users)
    |> Map.put(:network_memberships, __MODULE__.Nobody)
  end

  defmodule Nobody do
    @moduledoc false
    def member?(_user_id), do: false
  end

  # an account with something in every table that knows about it
  defp account do
    user = Mothers.register_input()
    # as the open registration does: the code comes before the account
    {:ok, _} = RequestEmailCode.run(%{email: user.email, ip: "203.0.113.8"})

    :ok =
      RegisterUser.run(
        Map.put(user, :acceptance, %{number: nil, hash: "h", locale: "en"}),
        deps()
      )

    {:ok, _} = LogIn.run(%{email: user.email, password: user.password})
    {:ok, _} = RequestLoginCode.run(%{email: user.email, ip: "203.0.113.9"})
    _ = RequestPasswordRecovery.run(%{email: user.email, ip: "203.0.113.7"})

    {:ok, _} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: "Key",
        network: "acme",
        permissions: ["knowledge.claim.read"],
        actor: Actor.user(user.id, ["knowledge.claim.read"])
      })

    client = Ecto.UUID.generate()

    {:ok, _} =
      RecordConnection.run(%{
        user_id: user.id,
        network: "acme",
        client_id: client,
        client_name: "Muse",
        scopes: ["read"]
      })

    now = DateTime.utc_now()

    :ok =
      EctoRepository.insert_pin(%{
        id: Ecto.UUID.generate(),
        email: user.email,
        user_id: user.id,
        network_id: "acme",
        client_name: "Muse",
        scopes: ["read"],
        salt: "s",
        pin_hash: "h",
        ip_hash: "i",
        expires_at: now,
        inserted_at: now
      })

    Repo.query!(
      "INSERT INTO oauth_tokens (id, type, value, scope, sub, expires_at, inserted_at, updated_at) " <>
        "VALUES ($1, 'access_token', $2, 'net:acme', $3, 2000000000, now(), now())",
      [Ecto.UUID.bingenerate(), "value-" <> user.id, user.id]
    )

    user
  end

  defp rows(user) do
    id = Ecto.UUID.dump!(user.id)

    for {table, column, value} <- [
          {"accounts.users", "id", id},
          {"accounts.session_tokens", "user_id", id},
          {"accounts.api_keys", "owner_id", id},
          {"accounts.oauth_connections", "user_id", id},
          {"accounts.oauth_pins", "user_id", id},
          {"accounts.login_codes", "user_id", id},
          {"accounts.email_codes", "email", user.email},
          {"accounts.password_recovery_requests", "email", user.email},
          {"accounts.legal_acceptances", "user_id", id},
          {"oauth_tokens", "sub", user.id}
        ],
        into: %{} do
      %{rows: [[count]]} =
        Repo.query!("SELECT count(*) FROM #{table} WHERE #{column} = $1", [value])

      {table, count}
    end
  end

  test "OR15 LT11 every table forgets the account, the ones of another stay, and the e-mail is free" do
    gone = account()
    other = account()
    assert Enum.all?(rows(gone), fn {_, count} -> count > 0 end), inspect(rows(gone))
    before = rows(other)

    assert DeleteAccount.run(%{actor: Actor.system(), user_id: gone.id}, deps()) ==
             {:ok, :deleted}

    assert Enum.all?(rows(gone), fn {_, count} -> count == 0 end), inspect(rows(gone))
    assert rows(other) == before

    again = %{Mothers.register_input() | email: gone.email}
    assert :ok = RegisterUser.run(again, deps())
  end
end
