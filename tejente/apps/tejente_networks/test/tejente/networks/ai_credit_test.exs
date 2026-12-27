defmodule Tejente.Networks.AiCreditTest do
  # AIK7, AIK8: the AI credit of a network, the monthly cap of the instance and who pays each network.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.AddMember

  alias Tejente.Networks.Networks.Application.{
    ChangeRegistration,
    CreateNetwork,
    DeleteNetwork,
    ExportNetwork,
    GetRegistration,
    ListNetworks
  }

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId, Registration}

  alias Tejente.Networks.Settings.Application.{
    GetNetworkAiKey,
    LoadNetworkAiKey,
    RemoveNetworkAiKey,
    RequireNetworkAiKey,
    SaveNetworkAiKey
  }

  alias Tejente.Networks.Settings.Domain.AiCredit
  alias Tejente.Networks.Test.Deps
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.network.delete
                                  networks.network.export networks.network.list
                                  networks.network.require_ai_key networks.registration.manage))
  @secret "sk-or-v1-0123456789abcdef-wxyz"
  @granted ~U[2026-12-27 10:00:00.000000Z]

  defp world do
    deps = Deps.networks()

    {:ok, _} =
      CreateNetwork.run(
        %{actor: @instance, id: "estudio", name: "estudio", settings: %{areas: []}},
        deps
      )

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: "u-ana",
          actor_id: "ana",
          kind: :person,
          roles: [],
          admin: true
        },
        deps
      )

    deps
  end

  # a network born from open registration
  defp open(deps, id, required) do
    {network, _events} = Network.open(NetworkId.new!(id), id, "u-" <> id)
    :ok = deps.repository.save(network)
    :ok = deps.repository.require_ai_key(network.id, required)
    deps
  end

  defp grant(deps, network \\ "estudio") do
    :ok =
      deps.ai_credits.save(%AiCredit{
        network_id: network,
        credit_usd: Decimal.new("1.00"),
        granted_at: @granted
      })

    deps
  end

  defp load(deps, network \\ "estudio") do
    {:ok, answer} = LoadNetworkAiKey.run(%{actor: Actor.system(), network: network}, deps)
    answer
  end

  defp admin(extra), do: Map.merge(%{actor: Actor.user("u-ana", []), network: "estudio"}, extra)

  defp save_key(deps),
    do: :ok = SaveNetworkAiKey.run(admin(%{secret: @secret, test: fn _ -> :ok end}), deps)

  defp listed(deps, id \\ "estudio") do
    {:ok, networks} = ListNetworks.run(%{actor: @instance}, deps)
    Enum.find(networks, &(&1.id == id)).ai_key
  end

  defp cap(deps, value),
    do: ChangeRegistration.run(%{actor: @instance, ai_monthly_cap_usd: value}, deps)

  test "AIK8 the monthly cap is 100.00 and takes more than 0, at most 100000 and two decimals" do
    deps = world()
    assert %Registration{ai_monthly_cap_usd: default} = %Registration{}
    assert Decimal.equal?(default, "100.00")

    for good <- [Decimal.new("0.01"), Decimal.new("12.5"), Decimal.new("100000"), 7] do
      assert {:ok, _} = cap(deps, good)
      {:ok, view} = GetRegistration.run(%{actor: @instance}, deps)
      assert Decimal.equal?(view.ai_monthly_cap_usd, Decimal.new(good))
    end

    for wrong <- [
          Decimal.new("0"),
          Decimal.new("-1"),
          Decimal.new("100000.01"),
          Decimal.new("1.005"),
          Decimal.new("NaN"),
          Decimal.new("Infinity"),
          "10",
          1.5,
          nil
        ] do
      assert {:error, {:invalid, Registration, :ai_monthly_cap_usd}} = cap(deps, wrong)
    end

    {:ok, view} = GetRegistration.run(%{actor: @instance}, deps)
    assert Decimal.equal?(view.ai_monthly_cap_usd, 7)
  end

  test "AIK7 a network with a credit is paid with it, also when a key of its own is demanded" do
    deps = world() |> grant()
    assert {:ok, _} = cap(deps, Decimal.new("20"))

    assert {:credit, %{credit_usd: credit, granted_at: @granted, monthly_cap_usd: cap}} =
             load(deps)

    assert Decimal.equal?(credit, 1)
    assert Decimal.equal?(cap, 20)

    :ok = deps.repository.require_ai_key(NetworkId.new!("estudio"), true)
    assert {:credit, _} = load(deps)
  end

  test "AIK7 a key of its own wins over the credit, and removing it leaves the credit" do
    deps = world() |> grant()
    save_key(deps)
    assert {:ready, _} = load(deps)
    assert :ok = RemoveNetworkAiKey.run(admin(%{}), deps)
    assert {:credit, _} = load(deps)
  end

  test "AIK7 a network of open origin with no credit is never paid by the instance" do
    deps = world()

    for {id, required} <- [{"abierta", true}, {"antigua", false}] do
      open(deps, id, required)
      assert :required = load(deps, id)
      assert %{required: true, set: false, credit: nil} = listed(deps, id)
    end

    # the instance's own networks are as before
    assert :none = load(deps)
    assert %{required: false, set: false, credit: nil} = listed(deps)
  end

  test "AIK7 the demand of a network of open origin is not changed" do
    deps = world() |> open("abierta", true)

    for required <- [true, false] do
      assert {:error, {:open_network, "abierta"}} =
               RequireNetworkAiKey.run(
                 %{actor: @instance, id: "abierta", required: required},
                 deps
               )
    end

    assert %{own_ai_key_required: true} = deps.repository.search(NetworkId.new!("abierta"))
    assert deps.admin_log.list("abierta", %{limit: 20}) == []
  end

  test "AIK8 the administrators and the instance are told that a credit pays it" do
    deps = world()
    assert {:ok, %{credit?: false}} = GetNetworkAiKey.run(admin(%{}), deps)
    grant(deps)
    :ok = deps.repository.require_ai_key(NetworkId.new!("estudio"), true)

    assert {:ok, %{required?: true, credit?: true, key: nil}} =
             GetNetworkAiKey.run(admin(%{}), deps)

    assert %{required: true, set: false, credit: %{credit_usd: credit, granted_at: @granted}} =
             listed(deps)

    assert Decimal.equal?(credit, 1)
  end

  test "OR19 OR21 both are told the credit, since when and the cap it is compared with" do
    deps = world()
    assert {:ok, %{credit: nil}} = GetNetworkAiKey.run(admin(%{}), deps)
    assert %{credit: nil} = listed(deps)

    grant(deps)
    {:ok, _} = cap(deps, Decimal.new("20"))

    assert {:ok, %{credit: told}} = GetNetworkAiKey.run(admin(%{}), deps)
    assert %{granted_at: @granted, credit_usd: credit, monthly_cap_usd: cap} = told
    assert Decimal.equal?(credit, 1)
    assert Decimal.equal?(cap, 20)
    assert listed(deps).credit == told
  end

  test "AIK7 deleting the network removes its credit, and it is not exported" do
    deps = world() |> grant() |> grant("taller")
    {:ok, export} = ExportNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    refute inspect(export) =~ "credit_usd"

    {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert deps.ai_credits.get("estudio") == nil
    assert %AiCredit{} = deps.ai_credits.get("taller")
  end
end
