defmodule Tejente.Accounts.Integration.EmailCodeRepositoryTest do
  @moduledoc "ON38 with the real adapters: the table, the atomic attempts and the single use."
  # shared sandbox: the concurrent tests use the connection of the test from other processes
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.Users.Application.{RequestEmailCode, VerifyEmailCode}
  alias Tejente.Accounts.Users.Infrastructure.Persistence.EctoEmailCodeRepository, as: Codes

  defp issue(email \\ "ana@example.com") do
    {:ok, %{request_id: id, delivery: %{code: code}}} =
      RequestEmailCode.run(%{email: email, ip: "203.0.113.9"})

    {id, code}
  end

  defp verify(id, code),
    do: VerifyEmailCode.run(%{email: "ana@example.com", request_id: id, code: code})

  test "ON38 the code is stored only as salt and hash, the address only as a hash" do
    {id, code} = issue()

    assert %{rows: [["ana@example.com", salt, hash, ip_hash, 0, nil]]} =
             Repo.query!(
               "SELECT email, salt, code_hash, ip_hash, attempts, used_at FROM accounts.email_codes"
             )

    assert byte_size(salt) == 16 and byte_size(hash) == 32
    refute ip_hash =~ "203.0.113.9"
    assert id != code
    assert Codes.count(:email, "ana@example.com", DateTime.add(DateTime.utc_now(), -60)) == 1

    assert %{rows: [[0]]} =
             Repo.query!("SELECT count(*) FROM accounts.domain_events")

    assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM accounts.login_codes")
  end

  test "ON38 the attempts are taken atomically: concurrent wrong guesses never exceed five" do
    {id, _code} = issue()
    now = DateTime.utc_now()

    results =
      1..30
      |> Task.async_stream(fn _ -> Codes.claim_attempt(id, now, 5) end, max_concurrency: 15)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(results, &match?({:ok, _}, &1)) == 5
  end

  test "ON38 of simultaneous uses of the right code exactly one succeeds" do
    {id, code} = issue()

    results =
      1..5
      |> Task.async_stream(fn _ -> verify(id, code) end, max_concurrency: 5, timeout: 30_000)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(results, &(&1 == :ok)) == 1
    assert Enum.count(results, &(&1 == {:error, :invalid_code})) == 4
  end
end
