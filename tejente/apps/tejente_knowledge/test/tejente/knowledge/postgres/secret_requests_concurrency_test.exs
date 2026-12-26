defmodule Tejente.Knowledge.Postgres.SecretRequestsConcurrencyTest do
  # OS24, OS26, OS27 on PostgreSQL: requests that really run at the same time, on separate connections.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Secrets.Application.{
    AuditLog,
    Cancel,
    Paste,
    RequestSecret,
    RevealRequest
  }

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, Repo}
  alias Tejente.Knowledge.Test.Contracts.Scenario
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres
  @user "0190b0a0-0000-7000-8000-000000000001"

  setup_all do: Postgres.real_connections()

  setup do
    previous = Application.get_env(:tejente_knowledge, DiskVault)

    Application.put_env(:tejente_knowledge, DiskVault,
      key: :binary.copy(<<7>>, 32),
      dir: "unused"
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, DiskVault, previous),
        else: Application.delete_env(:tejente_knowledge, DiskVault)
    end)

    %{d: Scenario.new(Postgres.empty_stores()).d}
  end

  defp times(n, fun),
    do: 1..n |> Enum.map(&Task.async(fn -> fun.(&1) end)) |> Task.await_many(30_000)

  # the requester, signed in on the web
  defp web(d),
    do: %{d | scope: Scope.new(d.scope.network_id, d.scope.handle, %{actor: "ana"})}

  defp request(d) do
    {:ok, asked} =
      RequestSecret.run(d, "ana", %{
        subject: "Wifi",
        ttl_seconds: nil,
        recipient_email: nil,
        mail?: false,
        owner_user_id: @user
      })

    asked
  end

  defp paste(d, token, text),
    do: Paste.run(d, %{token: token, pin: nil, content: fn -> text end})

  defp reveal(d, id),
    do: RevealRequest.run(web(d), "ana", %{secret_id: id, owner_user_id: @user})

  defp cancel(d, id),
    do: Cancel.run(web(d), "ana", %{secret_id: id, owner_user_id: @user})

  defp actions(d) do
    {:ok, %{entries: entries}} = AuditLog.run(d, "ana", %{limit: 100})
    Enum.frequencies_by(entries, & &1.action)
  end

  defp stored(id) do
    %{rows: [row]} =
      Repo.query!(
        "SELECT state, ciphertext IS NULL, iv IS NULL FROM knowledge.secret_requests WHERE id = $1",
        [id]
      )

    row
  end

  test "OS24 of simultaneous pastes exactly one is stored", %{d: d} do
    for _round <- 1..5 do
      %{secret_id: id, token: token} = request(d)
      results = times(8, fn n -> {n, paste(d, token, "text #{n}")} end)

      assert [{winner, _}] = Enum.filter(results, &match?({_, {:ok, _}}, &1))
      assert Enum.count(results, &match?({_, {:error, %{code: :gone}}}, &1)) == 7
      assert reveal(d, id) == {:ok, %{content: "text #{winner}", subject: "Wifi"}}
    end

    assert actions(d).pasted == 5
  end

  test "OS26 of simultaneous reveals exactly one gets the text", %{d: d} do
    for _round <- 1..5 do
      %{secret_id: id, token: token} = request(d)
      {:ok, _} = paste(d, token, "the text")
      results = times(8, fn _ -> reveal(d, id) end)

      assert Enum.filter(results, &match?({:ok, _}, &1)) == [
               ok: %{content: "the text", subject: "Wifi"}
             ]

      assert Enum.count(results, &match?({:error, %{code: :invalid_transition}}, &1)) == 7
      assert stored(id) == ["revealed", true, true]
    end

    assert actions(d).collected == 5
  end

  test "OS26 OS27 of a reveal and a cancel at once one wins and nothing decryptable stays", %{
    d: d
  } do
    for round <- 1..10 do
      %{secret_id: id, token: token} = request(d)
      {:ok, _} = paste(d, token, "the text")
      calls = [reveal: fn -> reveal(d, id) end, cancel: fn -> cancel(d, id) end]
      calls = if rem(round, 2) == 0, do: Enum.reverse(calls), else: calls

      results =
        calls
        |> Enum.map(fn {name, fun} -> {name, Task.async(fun)} end)
        |> Map.new(fn {name, task} -> {name, Task.await(task, 30_000)} end)

      case results do
        %{reveal: {:ok, %{content: "the text"}}, cancel: {:error, _}} ->
          assert stored(id) == ["revealed", true, true]

        %{reveal: {:error, _}, cancel: {:ok, _}} ->
          assert stored(id) == ["cancelled", true, true]
      end
    end

    counts = actions(d)
    assert Map.get(counts, :collected, 0) + Map.get(counts, :cancelled, 0) == 10
  end
end
