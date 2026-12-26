defmodule Tejente.Knowledge.Postgres.SecretsConcurrencyTest do
  # OS6, OS7 on PostgreSQL: requests that really run at the same time, on separate connections.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Secrets.Application.{AuditLog, Create, RequestPin, Reveal}
  alias Tejente.Knowledge.Test.Contracts.Scenario
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{d: Scenario.new(Postgres.empty_stores()).d}
  end

  defp times(n, fun),
    do: 1..n |> Enum.map(&Task.async(fn -> fun.(&1) end)) |> Task.await_many(30_000)

  defp create(d, email) do
    {:ok, created} =
      Create.run(d, "ana", %{
        subject: "Wifi",
        ciphertext: :binary.copy(<<2>>, 40),
        iv: :binary.copy(<<1>>, 12),
        ttl_seconds: nil,
        recipient_email: email,
        mail?: email != nil,
        owner_user_id: "0190b0a0-0000-7000-8000-000000000001"
      })

    created
  end

  defp actions(d) do
    {:ok, %{entries: entries}} = AuditLog.run(d, "ana", %{limit: 100})
    Enum.frequencies_by(entries, & &1.action)
  end

  test "OS6 of simultaneous reveals exactly one gets the content", %{d: d} do
    for _round <- 1..5 do
      %{token: token} = create(d, nil)
      results = times(8, fn _ -> Reveal.run(d, %{token: token, pin: nil}) end)

      assert [{:ok, %{ciphertext: _}}] = Enum.filter(results, &match?({:ok, _}, &1))
      assert Enum.count(results, &match?({:error, %{code: :gone}}, &1)) == 7
    end

    assert actions(d).collected == 5
  end

  test "OS7 simultaneous PIN attempts are no more than 5", %{d: d} do
    %{token: token} = create(d, "guest@example.com")
    {:ok, %{delivery: %{pin: pin}}} = RequestPin.run(d, %{token: token, ip: "10.0.0.1"})
    wrong = if pin == "000000", do: "000001", else: "000000"

    results = times(20, fn _ -> Reveal.run(d, %{token: token, pin: wrong}) end)
    assert Enum.all?(results, &match?({:error, %{code: :invalid_pin}}, &1))

    %{rows: [[attempts]]} =
      Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
        "SELECT attempts FROM knowledge.secret_pins"
      )

    assert attempts == 5
    assert actions(d).pin_failed == 5
    # that PIN is dead, the right one included
    assert {:error, %{code: :invalid_pin}} = Reveal.run(d, %{token: token, pin: pin})
  end
end
