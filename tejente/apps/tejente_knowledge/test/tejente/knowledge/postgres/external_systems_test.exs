defmodule Tejente.Knowledge.Postgres.ExternalSystemsTest do
  # The tables of the external systems (XS11, XS12, ADR-141).
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.ExternalSystems.Infrastructure.EctoSystemStore
  alias Tejente.Knowledge.Shared.Application.PurgeNetwork
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoNetworkData, EctoUnitOfWork, Repo}
  alias Tejente.Knowledge.Test.{Fixture, Postgres}

  @moduletag :postgres

  @url "https://hooks.example.com/in?key=plain-in-url"
  @secret "whsec_cGxhaW4tc2VjcmV0LXZhbHVl"

  setup_all do: Postgres.real_connections()

  setup do
    %{d: d} = Fixture.setup()
    Postgres.empty!()
    %{d: struct!(d, Postgres.stores())}
  end

  defp system(id) do
    %ExternalSystem{
      id: id,
      name: "n8n " <> id,
      created_by: "marta",
      created_at: ~U[2026-12-10 10:00:00.000000Z],
      confirmed: %Endpoint{url: @url, secret: @secret},
      draft: %Endpoint{url: @url <> "2", secret: @secret}
    }
  end

  defp keep(scope, id) do
    EctoUnitOfWork.in_area(scope, "_external_systems", fn tx ->
      :ok = EctoSystemStore.insert(tx, system(id))

      :ok =
        EctoSystemStore.add_pin(tx, %{
          id: "p" <> id,
          system_id: id,
          requester: "marta",
          email: "marta@example.com",
          ip_hash: nil,
          salt: "salt",
          pin_hash: "hash",
          expires_at: ~U[2026-12-10 10:10:00.000000Z],
          inserted_at: ~U[2026-12-10 10:00:00.000000Z]
        })

      :ok =
        EctoSystemStore.log(tx, %{
          id: "h" <> id,
          system_id: id,
          action: :registered,
          actor: "marta",
          at: ~U[2026-12-10 10:00:00.000000Z]
        })
    end)
  end

  defp everything(table),
    do:
      Repo.query!("SELECT * FROM knowledge.#{table}").rows
      |> inspect(limit: :infinity, binaries: :as_binaries)

  test "XS11 the secret and the address are encrypted in their table", %{d: d} do
    keep(d.scope, "x1")

    %{rows: [[confirmed, draft]]} =
      Repo.query!("SELECT confirmed_sealed, draft_sealed FROM knowledge.external_systems")

    for sealed <- [confirmed, draft] do
      assert :binary.match(sealed, "plain-in-url") == :nomatch
      assert :binary.match(sealed, "hooks.example.com") == :nomatch
      assert :binary.match(sealed, @secret) == :nomatch
    end

    for table <- ~w(external_systems external_system_pins external_system_history),
        row <- Repo.query!("SELECT row_to_json(t)::text FROM knowledge.#{table} t").rows do
      refute hd(row) =~ "example.com/in"
      refute hd(row) =~ @secret
    end

    assert everything("external_systems") != ""
  end

  test "XS11 a row sealed for one network does not open in another", %{d: d} do
    keep(d.scope, "x1")
    Repo.query!("UPDATE knowledge.external_systems SET network_id = 'other'")

    moved = EctoSystemStore.get(%{d.scope | network_id: "other"}, "x1")

    assert moved.confirmed.url == nil
    assert moved.confirmed.secret == nil
  end

  test "XS12 a system of a network is invisible to another and is deleted with it", %{d: d} do
    other = %{d.scope | network_id: "other"}
    keep(d.scope, "x1")
    keep(other, "x2")

    assert [%{id: "x1"}] = EctoSystemStore.list(d.scope)
    assert EctoSystemStore.get(other, "x1") == nil
    assert EctoSystemStore.history(other, "x1") == []

    :ok = PurgeNetwork.run(%{d | network_data: EctoNetworkData, vault: nil})

    assert EctoSystemStore.list(d.scope) == []

    for table <- ~w(external_systems external_system_pins external_system_history) do
      assert [["other"]] = Repo.query!("SELECT DISTINCT network_id FROM knowledge.#{table}").rows
    end
  end

  test "XS12 row level security hides the systems of another network", %{d: d} do
    keep(d.scope, "x1")

    for table <- ~w(external_systems external_system_pins external_system_history) do
      {:ok, rows} =
        Repo.transaction(fn ->
          Repo.query!(
            "SELECT set_config('app.network_id', 'other', true), set_config('role', 'tejente_app', true)"
          )

          rows = Repo.query!("SELECT * FROM knowledge.#{table} /* network_id */").rows
          Repo.query!("SELECT set_config('role', 'none', true)")
          rows
        end)

      assert rows == []
    end
  end
end
