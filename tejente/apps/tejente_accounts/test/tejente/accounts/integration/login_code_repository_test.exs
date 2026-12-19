defmodule Tejente.Accounts.Integration.LoginCodeRepositoryTest do
  @moduledoc "CL2..CL5 with the real adapters: the table, the atomic attempts and the single use."
  # shared sandbox: the concurrent tests use the connection of the test from other processes
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.Test.Mothers

  alias Tejente.Accounts.Users.Application.{
    FindActorBySessionToken,
    RequestLoginCode,
    VerifyLoginCode
  }

  alias Tejente.Accounts.Users.Infrastructure.Persistence.EctoLoginCodeRepository, as: Codes

  setup do
    {:ok,
     user:
       Mothers.registered_user(
         [],
         Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
       )}
  end

  defp issue(user, ip \\ "203.0.113.9") do
    {:ok, %{request_id: id, delivery: %{code: code}}} =
      RequestLoginCode.run(%{email: user.email, ip: ip})

    {id, code}
  end

  defp verify(user, id, code),
    do: VerifyLoginCode.run(%{email: user.email, request_id: id, code: code})

  test "CL2 CL3 every request is recorded, the code only as salt and hash, the address only as a hash",
       ctx do
    {id, code} = issue(ctx.user)

    {:ok, %{delivery: nil}} =
      RequestLoginCode.run(%{email: "ghost@example.com", ip: "203.0.113.9"})

    assert %{rows: rows} =
             Repo.query!(
               "SELECT email, user_id, salt, code_hash, ip_hash, attempts, used_at FROM accounts.login_codes ORDER BY inserted_at"
             )

    assert [[email, user_id, salt, hash, ip_hash, 0, nil], [ghost, nil, _, _, _, 0, nil]] = rows
    assert email == ctx.user.email
    assert ghost == "ghost@example.com"
    assert Ecto.UUID.load!(user_id) == ctx.user.id
    assert byte_size(salt) == 16 and byte_size(hash) == 32
    refute inspect(rows) =~ code
    refute ip_hash =~ "203.0.113.9"
    assert id != code
  end

  test "CL4 the attempts are taken atomically: concurrent wrong guesses never exceed five", ctx do
    {id, _code} = issue(ctx.user)
    now = DateTime.utc_now()

    results =
      1..30
      |> Task.async_stream(fn _ -> Codes.claim_attempt(id, now, 5) end, max_concurrency: 15)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(results, &match?({:ok, _}, &1)) == 5
    assert Enum.count(results, &(&1 == :error)) == 25
    assert %{rows: [[5]]} = Repo.query!("SELECT attempts FROM accounts.login_codes")
  end

  test "CL4 CL5 two simultaneous uses of the right code open exactly one session", ctx do
    {id, code} = issue(ctx.user)

    results =
      1..6
      |> Task.async_stream(fn _ -> verify(ctx.user, id, code) end,
        max_concurrency: 6,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert [{:ok, token}] = Enum.filter(results, &match?({:ok, _}, &1))
    assert Enum.count(results, &(&1 == {:error, :invalid_code})) == 5
    assert {:ok, _} = FindActorBySessionToken.run(%{token: token})

    assert %{rows: [[1]]} =
             Repo.query!("SELECT count(*) FROM accounts.session_tokens WHERE context = 'session'")

    assert %{rows: [[1]]} =
             Repo.query!(
               "SELECT count(*) FROM accounts.domain_events WHERE name = 'accounts.user.code_login.v1'"
             )
  end

  test "CL5 the event carries the user id and nothing else, never the code", ctx do
    {id, code} = issue(ctx.user)
    {:ok, _} = verify(ctx.user, id, code)

    assert %{rows: [[payload]]} =
             Repo.query!(
               "SELECT payload::text FROM accounts.domain_events WHERE name = 'accounts.user.code_login.v1'"
             )

    assert Jason.decode!(payload) == %{"user_id" => ctx.user.id}
    refute payload =~ code
  end

  test "CL4 a code of an address without account can never be verified", ctx do
    {:ok, %{request_id: ghost}} =
      RequestLoginCode.run(%{email: "ghost@example.com", ip: "203.0.113.9"})

    assert {:error, :invalid_code} = verify(ctx.user, ghost, "123456")
    assert :error = Codes.claim_attempt(ghost, DateTime.utc_now(), 5)
  end
end
