defmodule Tejente.Accounts.Integration.AccountsRepositoriesTest do
  @moduledoc "Real adapters: Ecto repositories, PBKDF2 hasher and the outbox."
  use Tejente.Accounts.Test.DataCase, async: true

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, FindActorByApiKey, RevokeApiKey}
  alias Tejente.Accounts.Test.{Generators, Mothers}

  alias Tejente.Accounts.Users.Application.{
    ChangeLocale,
    ChangeTemporaryPassword,
    CreateTemporaryUser,
    FindActorBySessionToken,
    FindLocale,
    FindLoginInfo,
    GrantRole,
    ListSessions,
    LogIn,
    LogOut,
    RegisterUser,
    ResetPassword,
    RevokeOtherSessions,
    RevokeRole,
    RevokeSession
  }

  alias Tejente.Accounts.Users.Infrastructure.Pbkdf2PasswordHasher
  alias Tejente.Shared.Actor

  test "AH4 the last access is stored in the column and read back with the creation date" do
    user =
      Mothers.registered_user(
        [],
        Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
      )

    read = fn -> FindLoginInfo.run(%{actor: Actor.system(), user_ids: [user.id]}) end

    assert {:ok, %{} = before} = read.()
    assert %{last_login_at: nil, created_at: %DateTime{}} = before[user.id]

    {:ok, _} = LogIn.run(%{email: user.email, password: user.password})
    assert {:ok, after_login} = read.()
    assert %DateTime{} = after_login[user.id].last_login_at
  end

  test "I18N1 the language is stored in the column and read back" do
    user =
      Mothers.registered_user(
        [],
        Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
      )

    actor = Actor.user(user.id, [])

    assert {:ok, nil} = FindLocale.run(%{actor: actor})
    assert :ok = ChangeLocale.run(%{actor: actor, locale: "es"})
    assert {:ok, "es"} = FindLocale.run(%{actor: actor})

    assert %{rows: [["es"]]} =
             Ecto.Adapters.SQL.query!(
               Repo,
               "SELECT locale FROM accounts.users WHERE id = $1",
               [Ecto.UUID.dump!(user.id)]
             )
  end

  test "AUTH1+AUTH2 register, log in, resolve, log out" do
    user =
      Mothers.registered_user(
        ["operator"],
        Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
      )

    assert %{rows: [[hashed]]} =
             Repo.query!("SELECT hashed_password FROM accounts.users WHERE email = $1", [
               user.email
             ])

    assert "$pbkdf2-sha512$" <> _ = hashed

    assert {:error, {:email_taken, _}} =
             RegisterUser.run(Mothers.register_input(email: String.upcase(user.email)))

    {:ok, token} = LogIn.run(%{email: user.email, password: user.password})
    assert {:ok, %Actor{kind: :user}} = FindActorBySessionToken.run(%{token: token})
    :ok = LogOut.run(%{token: token})
    assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: token})

    assert %{rows: [[n]]} =
             Repo.query!(
               "SELECT count(*) FROM accounts.domain_events WHERE name LIKE 'accounts.user.%'"
             )

    assert n == 2
  end

  test "PWR2-PWR5 recovery with the real adapters: hash only in the database, one use, event with ids" do
    alias Tejente.Accounts.Users.Application.{RecoverPassword, RequestPasswordRecovery}

    user =
      Mothers.registered_user(
        [],
        Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
      )

    {:ok, old} = LogIn.run(%{email: user.email, password: user.password})

    assert {:ok, %{delivery: %{token: token}}} =
             RequestPasswordRecovery.run(%{email: user.email, ip: "203.0.113.9"})

    assert %{rows: [[hash, context]]} =
             Repo.query!(
               "SELECT token_hash, context FROM accounts.session_tokens WHERE context = 'password_recovery'"
             )

    assert context == "password_recovery"
    assert hash == :crypto.hash(:sha256, Base.url_decode64!(token, padding: false))
    refute Base.url_encode64(hash, padding: false) == token

    # the request is recorded (e-mail and a hash of the address, never the address)
    assert %{rows: [[email, ip_hash]]} =
             Repo.query!("SELECT email, ip_hash FROM accounts.password_recovery_requests")

    assert email == user.email
    refute ip_hash =~ "203.0.113.9"

    assert {:ok, session} =
             RecoverPassword.run(%{token: token, new_password: "my own long phrase"})

    assert {:ok, _} = FindActorBySessionToken.run(%{token: session})
    assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: old})

    assert {:error, :invalid_token} =
             RecoverPassword.run(%{token: token, new_password: "another long phrase"})

    assert %{rows: [[1]]} =
             Repo.query!(
               "SELECT count(*) FROM accounts.domain_events WHERE name = 'accounts.user.password_recovered.v1'"
             )

    assert %{rows: [[0]]} =
             Repo.query!(
               "SELECT count(*) FROM accounts.domain_events WHERE payload::text LIKE '%' || $1 || '%'",
               [token]
             )
  end

  test "AUTH5-AUTH7 API keys persist hashed, resolve and revoke" do
    user =
      Mothers.registered_user(
        ["operator"],
        Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
      )

    owner = Actor.user(user.id, ["ops.outbox.manage"])
    id = Tejente.Accounts.Test.Generators.random_uuid()

    {:ok, %{token: token}} =
      CreateApiKey.run(%{
        id: id,
        name: "CI",
        permissions: ["ops.outbox.manage"],
        network: "acme",
        actor: owner
      })

    "ak_" <> rest = token
    [_prefix, secret] = String.split(rest, "_", parts: 2)
    assert %{rows: [[stored]]} = Repo.query!("SELECT secret_hash FROM accounts.api_keys")
    assert stored == :crypto.hash(:sha256, secret)

    assert {:ok, %Actor{kind: :agent, on_behalf_of: on_behalf_of, network: "acme"}} =
             FindActorByApiKey.run(%{token: token})

    assert on_behalf_of == user.id

    assert %{rows: [[%NaiveDateTime{}]]} =
             Repo.query!("SELECT last_used_at FROM accounts.api_keys")

    :ok = RevokeApiKey.run(%{id: id, actor: owner})
    assert {:error, :invalid_api_key} = FindActorByApiKey.run(%{token: token})
  end

  test "AK1 a full key is stored as full with no list and resolves to the owner's permissions" do
    user =
      Mothers.registered_user(
        ["operator"],
        Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
      )

    owner = Actor.user(user.id, ["ops.outbox.manage"])
    id = Tejente.Accounts.Test.Generators.random_uuid()

    {:ok, %{token: token}} =
      CreateApiKey.run(%{id: id, name: "everything", full: true, network: "acme", actor: owner})

    assert %{rows: [[true, []]]} =
             Repo.query!("SELECT \"full\", permissions FROM accounts.api_keys")

    assert {:ok, %Actor{permissions: perms}} = FindActorByApiKey.run(%{token: token})
    assert "knowledge.claim.read" in perms
    refute "ops.outbox.manage" in perms
  end

  describe "temporary passwords and sessions on the real tables (AUTH12..AUTH16)" do
    defp admin(permissions), do: Actor.user(Generators.random_uuid(), permissions)

    defp create_temporary(email \\ Mothers.email()) do
      {:ok, %{user_id: id, temporary_password: password}} =
        CreateTemporaryUser.run(%{
          actor: admin(["accounts.user.create_temporary"]),
          id: Generators.random_uuid(),
          email: email
        })

      %{id: id, email: email, password: password}
    end

    test "AUTH12 AUTH14 a temporary account is stored hashed, signs in only to change its password" do
      user = create_temporary()

      assert %{rows: [[true, %NaiveDateTime{}, nil, hashed]]} =
               Repo.query!(
                 "SELECT must_change_password, temporary_until, password_changed_at, hashed_password FROM accounts.users WHERE email = $1",
                 [user.email]
               )

      assert "$pbkdf2-sha512$" <> _ = hashed
      refute hashed =~ user.password

      assert {:password_change_required, token} =
               LogIn.run(%{email: user.email, password: user.password})

      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: token})

      assert {:ok, session} =
               ChangeTemporaryPassword.run(%{token: token, new_password: "my own long phrase"})

      assert {:ok, %Actor{kind: :user}} = FindActorBySessionToken.run(%{token: session})

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: user.email, password: user.password})

      assert {:ok, _} = LogIn.run(%{email: user.email, password: "my own long phrase"})

      assert %{rows: [[false, nil, %NaiveDateTime{}]]} =
               Repo.query!(
                 "SELECT must_change_password, temporary_until, password_changed_at FROM accounts.users WHERE email = $1",
                 [user.email]
               )

      assert %{rows: [[1, 1]]} =
               Repo.query!("""
               SELECT count(*) FILTER (WHERE name = 'accounts.user.created_by_admin.v1'),
                      count(*) FILTER (WHERE name = 'accounts.user.password_changed.v1')
               FROM accounts.domain_events WHERE name LIKE 'accounts.user.%'
               """)
    end

    test "AUTH14 AUTH15 no event, and no row of the outbox, carries a password" do
      user = create_temporary()

      {:password_change_required, token} =
        LogIn.run(%{email: user.email, password: user.password})

      {:ok, _session} =
        ChangeTemporaryPassword.run(%{token: token, new_password: "my own long phrase"})

      {:ok, %{temporary_password: reset}} =
        ResetPassword.run(%{
          actor: admin(["accounts.user.reset_password"]),
          user_id: user.id,
          network: "estudio",
          networks: ["estudio"],
          revoke_agents: false
        })

      %{rows: rows} = Repo.query!("SELECT payload::text FROM accounts.domain_events")
      text = Enum.map_join(rows, " ", &hd/1)

      for secret <- [user.password, reset, "my own long phrase"], do: refute(text =~ secret)
      assert text =~ "password_reset" or text =~ user.id
    end

    test "AUTH15 a reset closes every session of the person and no other person's" do
      one =
        Mothers.registered_user(
          [],
          Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
        )

      two =
        Mothers.registered_user(
          [],
          Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
        )

      {:ok, mine} = LogIn.run(%{email: one.email, password: one.password})
      {:ok, theirs} = LogIn.run(%{email: two.email, password: two.password})

      assert {:ok, %{temporary_password: pw}} =
               ResetPassword.run(%{
                 actor: admin(["accounts.user.reset_password"]),
                 user_id: one.id,
                 network: "acme",
                 networks: ["acme"],
                 revoke_agents: false
               })

      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: mine})
      assert {:ok, _} = FindActorBySessionToken.run(%{token: theirs})
      assert {:password_change_required, _} = LogIn.run(%{email: one.email, password: pw})
    end

    test "AUTH16 sessions are listed with their browser, closed one by one or all but the current" do
      user =
        Mothers.registered_user(
          [],
          Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
        )

      me = Actor.user(user.id, [])
      login = &LogIn.run(%{email: user.email, password: user.password, user_agent: &1})

      {:ok, laptop} = login.("Mozilla/5.0 (Macintosh) Safari/605.1.15")
      {:ok, phone} = login.("Mozilla/5.0 (iPhone) Safari/604.1")
      {:ok, tablet} = login.(String.duplicate("x", 400))

      {:ok, sessions} = ListSessions.run(%{actor: me, session_token: phone})
      assert length(sessions) == 3

      assert [%{current: false}, %{current: true}, %{current: false}] =
               Enum.sort_by(sessions, & &1.inserted_at, {:desc, DateTime})

      assert Enum.any?(sessions, &(&1.user_agent =~ "Macintosh"))
      assert Enum.all?(sessions, &(String.length(&1.user_agent) <= 255))

      other = Enum.find(sessions, &(&1.user_agent =~ "Macintosh"))
      assert :ok = RevokeSession.run(%{actor: me, id: other.id})
      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: laptop})

      assert {:error, :not_found} = RevokeSession.run(%{actor: me, id: other.id})
      assert {:error, :not_found} = RevokeSession.run(%{actor: me, id: "garbage"})

      assert :ok = RevokeOtherSessions.run(%{actor: me, session_token: phone})
      assert {:ok, _} = FindActorBySessionToken.run(%{token: phone})
      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: tablet})
    end
  end

  test "the PBKDF2 hasher verifies only the right password" do
    hashed = Pbkdf2PasswordHasher.hash("correct horse battery")
    assert Pbkdf2PasswordHasher.verify("correct horse battery", hashed)
    refute Pbkdf2PasswordHasher.verify("wrong", hashed)
    refute Pbkdf2PasswordHasher.verify("x", "garbage")
    refute Pbkdf2PasswordHasher.no_user_verify()
  end

  test "AUTH21 a stale save neither restores a revoked role nor erases a granted one" do
    deps = Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
    user = Mothers.registered_user(["operator"], deps)
    id = Tejente.Accounts.Shared.Domain.UserId.new!(user.id)
    change = %{user_id: user.id, role: "operator", actor: Actor.system()}

    with_role = deps.repository.search(id)
    :ok = RevokeRole.run(change)
    :ok = deps.repository.save(with_role)
    assert deps.repository.search(id).roles == []

    without_role = deps.repository.search(id)
    :ok = GrantRole.run(change)
    :ok = deps.repository.save(without_role)
    assert deps.repository.search(id).roles == ["operator"]
  end
end
