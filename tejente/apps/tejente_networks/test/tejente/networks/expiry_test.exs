defmodule Tejente.Networks.ExpiryTest do
  # OR12–OR14: a network of open origin ends on a date, told twice, and never without having told it.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Networks.Application.{
    ChangeRegistration,
    CreateNetwork,
    DeleteNetwork,
    ExpireNetworks,
    GetExpiry,
    GetLifetime,
    ListNetworks,
    OpenNetwork,
    SetExpiry
  }

  alias Tejente.Networks.Networks.Domain.{Expiry, NetworkId}
  alias Tejente.Networks.Test.{Deps, ExpiryNotifier, FixedClock}
  alias Tejente.NetworksContracts.{NetworkDeleted, NetworkExpired}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.registration.manage networks.network.create
                                  networks.network.delete networks.network.list))
  @born ~U[2026-12-12 10:00:00Z]

  defp opened(days) do
    deps = Deps.networks()

    {:ok, _} =
      ChangeRegistration.run(%{actor: @instance, open: true, days: days, max_networks: 9}, deps)

    deps
  end

  defp create(deps, id \\ "estudio", user \\ "u-ana") do
    {:ok, _} =
      OpenNetwork.run(
        %{
          actor: Actor.user(user, []),
          id: id,
          name: String.capitalize(id),
          actor_id: "ana",
          member_name: "Ana",
          secret: "sk-or-v1-0123456789abcdef-wxyz",
          test: fn _ -> :ok end
        },
        deps
      )

    deps
  end

  defp sweep(deps) do
    {:ok, done} = ExpireNetworks.run(%{}, deps)
    done |> Enum.reject(fn {_, ids} -> ids == [] end) |> Map.new()
  end

  defp status(deps, id \\ "estudio"), do: deps.repository.search(NetworkId.new!(id)).status

  defp set(deps, date, id \\ "estudio", actor \\ @instance),
    do: SetExpiry.run(%{actor: actor, id: id, expires_at: date}, deps)

  defp day(days), do: DateTime.add(@born, days * 86_400)

  test "OR12 with 0 days a network has no date, and the process does nothing" do
    deps = create(opened(0))
    assert deps.expiries.list() == []
    assert GetLifetime.run(%{}, deps) == {:ok, 0}
    FixedClock.advance_days(5000)
    assert sweep(deps) == %{}
    assert status(deps) == :active
  end

  test "OR12 the date is that of the days there were when it was born" do
    deps = create(opened(30))
    assert GetLifetime.run(%{}, deps) == {:ok, 30}
    {:ok, _} = ChangeRegistration.run(%{actor: @instance, days: 5}, deps)
    assert deps.expiries.get("estudio").expires_at == day(30)

    {:ok, _} = ChangeRegistration.run(%{actor: @instance, days: 0}, deps)
    assert deps.expiries.get("estudio").expires_at == day(30)
  end

  test "OR12 the days go from 0 to ten years" do
    deps = opened(0)

    for days <- [-1, 3651, "x"],
        do:
          assert(
            {:error, {:invalid, _, :days}} =
              ChangeRegistration.run(%{actor: @instance, days: days}, deps)
          )
  end

  test "OR13 OR14 it is told 7 days before and 1 day before, once each, and deleted on its date" do
    deps = create(opened(30))

    FixedClock.advance_days(22)
    assert sweep(deps) == %{}
    assert GetExpiry.run(%{network: "estudio"}, deps) == {:ok, nil}

    FixedClock.advance_days(1)
    assert GetExpiry.run(%{network: "estudio"}, deps) == {:ok, day(30)}
    assert sweep(deps) == %{notified: ["estudio"]}
    assert_received {:notice, notice}

    assert notice == %{
             network: "estudio",
             name: "Estudio",
             user_ids: ["u-ana"],
             ends_at: day(30),
             kind: :week
           }

    assert sweep(deps) == %{}
    FixedClock.advance_days(5)
    assert sweep(deps) == %{}

    FixedClock.advance_days(1)
    assert sweep(deps) == %{notified: ["estudio"]}
    assert_received {:notice, %{kind: :day, ends_at: ends_at}}
    assert ends_at == day(30)
    assert sweep(deps) == %{}
    refute_received {:notice, _}
    assert status(deps) == :active

    FixedClock.advance_days(1)
    assert sweep(deps) == %{deleted: ["estudio"]}
    assert status(deps) == :deleted
    assert deps.memberships.list("estudio") == []
    assert deps.ai_keys.networks() == []
    assert deps.expiries.list() == []
    events = Tejente.EventBus.InMemory.published()
    assert %NetworkDeleted{network_id: "estudio"} in events
    assert %NetworkExpired{network_id: "estudio", opened_by: "u-ana"} in events

    assert sweep(deps) == %{}
  end

  test "OR14 without the last notice it is not deleted, and the instance sees that it waits" do
    deps = create(opened(30))
    ExpiryNotifier.answer(:error)
    FixedClock.advance_days(29)
    assert sweep(deps) == %{waiting: ["estudio"]}
    FixedClock.advance_days(10)
    assert sweep(deps) == %{waiting: ["estudio"]}
    assert status(deps) == :active

    assert {:ok, [%{expiry: %{waiting?: true, ends_at: ends_at}}]} =
             ListNetworks.run(%{actor: @instance}, deps)

    assert ends_at == day(40)

    # the mail comes back: a whole day passes since the notice, which says the new date
    ExpiryNotifier.answer(:ok)
    assert sweep(deps) == %{notified: ["estudio"]}
    assert_received {:notice, %{kind: :day, ends_at: ^ends_at}}
    assert GetExpiry.run(%{network: "estudio"}, deps) == {:ok, day(40)}
    assert sweep(deps) == %{}

    assert {:ok, [%{expiry: %{waiting?: false}}]} = ListNetworks.run(%{actor: @instance}, deps)

    FixedClock.advance_days(1)
    assert sweep(deps) == %{deleted: ["estudio"]}
  end

  test "OR13 a life shorter than a week gets only the last notice" do
    deps = create(opened(3))
    assert sweep(deps) == %{}
    FixedClock.advance_days(2)
    assert sweep(deps) == %{notified: ["estudio"]}
    assert_received {:notice, %{kind: :day}}
    refute_received {:notice, _}
  end

  test "OR12 the instance puts the date off: the notices start again, and the admin log says it" do
    deps = create(opened(30))
    FixedClock.advance_days(29)
    assert sweep(deps) == %{notified: ["estudio"]}
    assert set(deps, day(60)) == {:ok, day(60)}
    FixedClock.advance_days(3)
    assert sweep(deps) == %{}
    assert GetExpiry.run(%{network: "estudio"}, deps) == {:ok, nil}

    assert Enum.any?(
             deps.admin_log.list("estudio", %{limit: 50}),
             &(&1.event == "settings.changed" and
                 &1.detail == %{"expires_at" => DateTime.to_iso8601(day(60))})
           )

    FixedClock.advance_days(21)
    assert sweep(deps) == %{notified: ["estudio"]}

    # and never
    assert set(deps, nil) == {:ok, nil}
    FixedClock.advance_days(500)
    assert sweep(deps) == %{}
    assert status(deps) == :active
  end

  test "OR13 a date put off while the notice goes out does not count as told" do
    deps = create(opened(30))
    FixedClock.advance_days(29)

    ExpiryNotifier.answer(fn ->
      {:ok, _} = set(deps, day(90))
      :ok
    end)

    sweep(deps)
    assert %Expiry{day_notice_at: nil, week_notice_at: nil} = deps.expiries.get("estudio")
    FixedClock.advance_days(1)
    assert sweep(deps) == %{}
    assert status(deps) == :active
  end

  test "OR12 only the instance, only a date to come, only a network of open origin that exists" do
    deps = create(opened(0))
    :ok = CreateNetwork.run(%{actor: @instance, id: "acme", name: "Acme"}, deps) |> created()

    assert {:error, {:forbidden, _}} = set(deps, day(9), "estudio", Actor.user("u-ana", []))
    assert set(deps, day(9), "acme") == {:error, :not_from_registration}
    assert {:error, {:not_found, _, "nada"}} = set(deps, day(9), "nada")

    for bad <- [@born, day(-1), day(3651), "2027-01-01"],
        do: assert({:error, {:invalid, Expiry, :expires_at}} = set(deps, bad))

    # an older one ends only when the instance gives it a date
    assert set(deps, day(9)) == {:ok, day(9)}
    FixedClock.advance_days(8)
    assert sweep(deps) == %{notified: ["estudio"]}

    assert DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps) |> created() == :ok
    assert deps.expiries.list() == []
    assert set(deps, day(20)) == {:error, {:network_deleted, "estudio"}}
  end

  test "OR14 what fails in one network does not stop the others, and is tried again" do
    deps = opened(30) |> create("alfa", "u-1") |> create("beta", "u-2")

    defmodule HalfBroken do
      def notify(%{network: "alfa"}), do: raise("the mail broke")
      def notify(_), do: :ok
    end

    FixedClock.advance_days(29)
    broken = %{deps | expiry_notifier: HalfBroken}
    assert {:ok, %{notified: ["beta"], failed: [{"alfa", why}]}} = ExpireNetworks.run(%{}, broken)
    assert why =~ "the mail broke"
    assert sweep(deps) == %{notified: ["alfa"]}
  end

  defp created(:ok), do: :ok
  defp created({:ok, _}), do: :ok
end
