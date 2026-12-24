defmodule Tejente.Networks.Postgres.ExpiryTest do
  # OR12–OR14 on the real tables and connections: once-only notices, and a date put off while the process runs.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Networks.Networks.Application.SetExpiry
  alias Tejente.Networks.Networks.Domain.{Expiry, Network, NetworkId}
  alias Tejente.Networks.Networks.Infrastructure.NetworkExpiryTicker, as: Ticker
  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoExpiryRepository, as: Expiries
  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository, as: Networks
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor

  @moduletag :postgres

  defmodule Notifier do
    @moduledoc false
    @key {__MODULE__, :fun}
    def set(fun), do: :persistent_term.put(@key, fun)
    def notify(notice), do: :persistent_term.get(@key).(notice)
  end

  setup do
    Sandbox.mode(Repo, :auto)
    original = Application.get_env(:tejente_networks, Tejente.Networks.Networks)

    Application.put_env(
      :tejente_networks,
      Tejente.Networks.Networks,
      Keyword.put(original, :expiry_notifier, Notifier)
    )

    clean()
    test = self()

    Notifier.set(fn notice ->
      send(test, {:notice, notice.network, notice.kind})
      :ok
    end)

    on_exit(fn ->
      Application.put_env(:tejente_networks, Tejente.Networks.Networks, original)
      clean()
      Sandbox.mode(Repo, :manual)
    end)
  end

  defp clean do
    Repo.query!("""
    TRUNCATE networks.domain_events, networks.event_deliveries, networks.admin_log, networks.settings,
      networks.memberships, networks.network_expiries, networks.networks RESTART IDENTITY CASCADE
    """)
  end

  defp from_now(seconds), do: DateTime.add(DateTime.utc_now(), seconds)

  # a network whose date is `seconds` from now
  defp network(id, seconds, fields \\ %{}) do
    {network, _} = Network.open(NetworkId.new!(id), id, Ecto.UUID.generate())
    :ok = Networks.save(network)

    expiry = %Expiry{network_id: id, expires_at: from_now(seconds), set_at: from_now(-999_999)}
    :ok = Expiries.save(struct!(expiry, fields))
    Expiries.get(id)
  end

  defp status(id), do: Networks.search(NetworkId.new!(id)).status

  defp put_off(id) do
    SetExpiry.run(%{
      actor: Actor.user("root", ["networks.registration.manage"]),
      id: id,
      expires_at: from_now(3_000_000)
    })
  end

  test "OR12 a date is kept whole, replaced and removed" do
    expiry = network("estudio", 100)
    assert Expiries.list() == [expiry]
    noticed = Expiry.notified(expiry, :day, DateTime.utc_now())
    :ok = Expiries.save(noticed)
    assert Expiries.list() == [noticed]
    :ok = Expiries.delete("estudio")
    assert Expiries.get("estudio") == nil
  end

  test "OR13 several servers at once send each notice once" do
    network("estudio", 3600)

    1..4 |> Enum.map(fn _ -> Task.async(&Ticker.tick/0) end) |> Task.await_many(30_000)
    Ticker.tick()

    assert_received {:notice, "estudio", :day}
    refute_received {:notice, _, _}
    assert Expiries.get("estudio").day_notice_at
  end

  test "OR14 its date deletes it, with both events in the outbox" do
    network("estudio", -10, %{day_notice_at: from_now(-90_000)})
    network("otro", -10, %{day_notice_at: from_now(-3_600)})
    :ok = Ticker.tick()
    assert status("estudio") == :deleted
    assert Expiries.get("estudio") == nil
    # a day has not passed since its notice
    assert status("otro") == :active

    assert %{rows: rows} =
             Repo.query!("SELECT name FROM networks.domain_events ORDER BY name")

    assert rows == [["networks.network.deleted.v1"], ["networks.network.expired.v1"]]
  end

  test "OR14 a date put off while the process runs saves the network" do
    # the first one gives the time to put off the second, already read as due
    network("alfa", 3600)
    network("beta", -10, %{day_notice_at: from_now(-90_000)})

    Notifier.set(fn _ ->
      {:ok, _} = put_off("beta")
      :ok
    end)

    :ok = Ticker.tick()
    assert status("beta") == :active
    assert %Expiry{day_notice_at: nil} = Expiries.get("beta")
  end

  test "OR14 the deletion waits for who is putting the date off, and then does nothing" do
    network("beta", -10, %{day_notice_at: from_now(-90_000)})
    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          {:ok, _} = put_off("beta")
          send(parent, :changed)
          receive do: (:commit -> :ok)
        end)
      end)

    assert_receive :changed, 5_000
    sweep = Task.async(&Ticker.tick/0)
    refute Task.yield(sweep, 300)
    send(holder.pid, :commit)
    Task.await(holder)
    Task.await(sweep)
    assert status("beta") == :active
  end
end
