defmodule Tejente.Networks.NetworkAiKeyTest do
  # AIK1, AIK2, AIK4: the OpenRouter key of a network: who may change it, what is kept and what is never told.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.AddMember

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    ExportNetwork,
    ListNetworks,
    SuspendNetwork
  }

  alias Tejente.Networks.Settings.Application.{
    GetNetworkAiKey,
    LoadNetworkAiKey,
    RecordNetworkAiKeyResult,
    RemoveNetworkAiKey,
    RequireNetworkAiKey,
    SaveNetworkAiKey
  }

  alias Tejente.Networks.Test.{Deps, FakeMailCipher}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.network.delete
                                  networks.network.export networks.network.suspend
                                  networks.network.list networks.network.require_ai_key
                                  networks.membership.invite_first_admin))
  @secret "sk-or-v1-0123456789abcdef-wxyz"
  @other "sk-or-v1-fedcba9876543210-stuv"

  defp world do
    deps = Deps.networks()

    for id <- ["estudio", "taller"] do
      {:ok, _} =
        CreateNetwork.run(%{actor: @instance, id: id, name: id, settings: %{areas: []}}, deps)
    end

    for {network, user, actor, admin} <- [
          {"estudio", "u-ana", "ana", true},
          {"estudio", "u-luis", "luis", false},
          {"taller", "u-eva", "eva", true}
        ] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: network,
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: [],
            admin: admin
          },
          deps
        )
    end

    deps
  end

  defp input(extra, actor \\ Actor.user("u-ana", [])),
    do: Map.merge(%{actor: actor, network: "estudio"}, extra)

  defp key(secret \\ @secret, test \\ fn _ -> :ok end), do: %{secret: secret, test: test}
  defp save(deps, extra \\ key()), do: SaveNetworkAiKey.run(input(extra), deps)

  defp get(deps),
    do: with({:ok, %{key: key}} <- GetNetworkAiKey.run(input(%{}), deps), do: {:ok, key})

  defp required?(deps) do
    {:ok, %{required?: required?}} = GetNetworkAiKey.run(input(%{}), deps)
    required?
  end

  defp demand(deps, required, actor \\ @instance),
    do: RequireNetworkAiKey.run(%{actor: actor, id: "estudio", required: required}, deps)

  defp listed(deps) do
    {:ok, networks} = ListNetworks.run(%{actor: @instance}, deps)
    Enum.find(networks, &(&1.id == "estudio")).ai_key
  end

  defp load(deps, network \\ "estudio"),
    do: LoadNetworkAiKey.run(%{actor: Actor.system(), network: network}, deps)

  defp changes(deps),
    do:
      Enum.filter(deps.admin_log.list("estudio", %{limit: 20}), &(&1.event == "settings.changed"))

  test "AIK1 an administrator saves, replaces and removes it, and reads only its last characters" do
    deps = world()
    assert {:ok, nil} = get(deps)

    assert :ok = save(deps, key("  " <> @secret <> "\n"))
    assert {:ok, %{last4: "wxyz", failure: nil, saved_at: %DateTime{}} = view} = get(deps)
    refute inspect(view) =~ @secret
    refute Map.has_key?(view, :secret)

    assert :ok = save(deps, key(@other))
    assert {:ok, %{last4: "stuv"}} = get(deps)

    assert :ok = RemoveNetworkAiKey.run(input(%{}), deps)
    assert {:ok, nil} = get(deps)
    assert {:ok, :none} = load(deps)
  end

  test "AIK1 it is stored encrypted and tied to its network; the log and the events hold no value" do
    deps = world()
    assert :ok = save(deps)
    stored = deps.ai_keys.get("estudio")
    refute stored.secret =~ @secret
    refute inspect(stored) =~ stored.secret
    assert :error = FakeMailCipher.decrypt("taller", stored.secret)

    assert [%{by: "ana", detail: %{"ai_key" => "saved"}}] = changes(deps)
    refute inspect(changes(deps)) =~ "wxyz"
    refute inspect(Tejente.EventBus.InMemory.published()) =~ @secret
  end

  test "AIK1 removing nothing writes nothing, and removing it is logged" do
    deps = world()
    assert :ok = RemoveNetworkAiKey.run(input(%{}), deps)
    assert changes(deps) == []
    assert :ok = save(deps)
    assert :ok = RemoveNetworkAiKey.run(input(%{}), deps)
    assert [%{detail: %{"ai_key" => "removed"}} | _] = changes(deps)
  end

  test "AIK1 a member, another admin, an agent key and the instance account read and change nothing" do
    deps = world()
    assert :ok = save(deps)
    before = deps.ai_keys.get("estudio")
    test = fn _ -> send(self(), :tested) && :ok end

    for actor <- [
          Actor.user("u-luis", []),
          Actor.user("u-eva", []),
          Actor.agent("key-1", "u-ana", [], "estudio"),
          @instance
        ],
        {use_case, extra} <- [
          {GetNetworkAiKey, %{}},
          {SaveNetworkAiKey, key(@other, test)},
          {RemoveNetworkAiKey, %{}}
        ] do
      assert {:error, {:forbidden, :network_admin}} = use_case.run(input(extra, actor), deps)
    end

    refute_received :tested
    assert deps.ai_keys.get("estudio") == before
  end

  test "AIK2 a failed test saves nothing and keeps what there was; it is given the key, wrapped" do
    deps = world()

    fail = fn secret ->
      send(self(), {:tested, secret.()})
      {:error, :no_credit}
    end

    assert {:error, {:test_failed, :no_credit}} = save(deps, key(@secret, fail))
    assert_received {:tested, @secret}
    assert {:ok, nil} = get(deps)
    assert changes(deps) == []

    assert :ok = save(deps)
    before = deps.ai_keys.get("estudio")
    assert {:error, _} = save(deps, key(@other, fail))
    assert deps.ai_keys.get("estudio") == before
  end

  test "AIK1 what cannot be a key is refused without testing it" do
    deps = world()
    test = fn _ -> send(self(), :tested) && :ok end

    for wrong <- [
          nil,
          "",
          "   ",
          "short",
          "sk-or-v1 with spaces inside it",
          "sk-or-v1-ñandú-0123456789",
          "sk-or-v1-0123456789\r\nx-other: 1",
          String.duplicate("k", 513)
        ] do
      assert {:error, {:invalid, _, :secret}} = save(deps, key(wrong, test))
    end

    refute_received :tested
  end

  test "AIK3 only the system actor loads it, wrapped, and each network has its own" do
    deps = world()
    assert {:ok, :none} = load(deps)
    assert :ok = save(deps)
    assert {:ok, {:ready, loaded}} = load(deps)
    refute inspect(loaded) =~ @secret
    assert loaded.secret.() == @secret
    refute loaded.failing?
    assert {:ok, :none} = load(deps, "taller")
    assert {:error, {:forbidden, :system}} = LoadNetworkAiKey.run(input(%{}), deps)
  end

  test "AIK4 one that cannot be read is told as a failure, never as having none" do
    deps = world()
    assert :ok = save(deps)
    FakeMailCipher.change_key()
    assert {:ok, %{failure: "unreadable"}} = get(deps)
    assert {:ok, {:unreadable, _}} = load(deps)
    assert :ok = save(deps)
    assert {:ok, %{failure: nil}} = get(deps)
  end

  test "AIK4 the failure is kept until a call works or it is saved again; an old one is ignored" do
    deps = world()
    assert :ok = save(deps)
    {:ok, {:ready, %{revision: revision}}} = load(deps)

    record = fn result, revision ->
      RecordNetworkAiKeyResult.run(
        %{actor: Actor.system(), network: "estudio", revision: revision, result: result},
        deps
      )
    end

    assert :ok = record.({:failed, :no_credit}, revision)
    assert {:ok, %{failure: "no_credit", failed_at: %DateTime{}}} = get(deps)
    assert {:ok, {:ready, %{failing?: true}}} = load(deps)
    assert %{set: true, failing: true} = listed(deps)
    assert :ok = record.(:ok, revision)
    assert %{set: true, failing: false} = listed(deps)
    assert {:ok, %{failure: nil}} = get(deps)

    assert :ok = record.({:failed, :rejected_key}, DateTime.add(revision, -1))
    assert {:ok, %{failure: nil}} = get(deps)

    assert {:error, {:forbidden, :system}} =
             RecordNetworkAiKeyResult.run(input(%{revision: revision, result: :ok}), deps)
  end

  test "AIK6 the instance demands it: until there is one the network has no key to use, not even the instance's" do
    deps = world()
    refute required?(deps)
    assert listed(deps) == %{required: false, set: false, failing: false, credit: nil}

    assert :ok = demand(deps, true)
    assert required?(deps)
    assert {:ok, :required} = load(deps)
    assert {:ok, :none} = load(deps, "taller")
    assert listed(deps) == %{required: true, set: false, failing: false, credit: nil}

    assert :ok = save(deps)
    assert {:ok, {:ready, _}} = load(deps)
    assert listed(deps) == %{required: true, set: true, failing: false, credit: nil}

    # removing it leaves the network to be finished again
    assert :ok = RemoveNetworkAiKey.run(input(%{}), deps)
    assert {:ok, :required} = load(deps)

    assert :ok = demand(deps, false)
    refute required?(deps)
    assert {:ok, :none} = load(deps)
  end

  test "AIK6 each change is logged once for the network, and the same again writes nothing" do
    deps = world()
    assert :ok = demand(deps, false)
    assert changes(deps) == []
    assert :ok = demand(deps, true)
    assert :ok = demand(deps, true)
    assert [%{by: "instance-admin", detail: %{"ai_key" => "required"}}] = changes(deps)
    assert :ok = demand(deps, false)
    assert [%{detail: %{"ai_key" => "optional"}}, _] = changes(deps)
  end

  test "AIK6 only the instance admin demands it, never an administrator of the network" do
    deps = world()

    for actor <- [Actor.user("u-ana", []), Actor.agent("key-1", "u-ana", [], "estudio")] do
      assert {:error, {:forbidden, "networks.network.require_ai_key"}} = demand(deps, true, actor)
    end

    refute required?(deps)
    {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert {:error, {:network_deleted, "estudio"}} = demand(deps, true)

    assert {:error, {:not_found, _, "nada"}} =
             RequireNetworkAiKey.run(%{actor: @instance, id: "nada", required: true}, deps)
  end

  test "AIK6 suspending or renaming the network does not lose it" do
    deps = world()
    assert :ok = demand(deps, true)
    {:ok, _} = SuspendNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert required?(deps)
  end

  defp meanwhile(:deleted, deps),
    do: {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)

  defp meanwhile(:suspended, deps),
    do: {:ok, _} = SuspendNetwork.run(%{actor: @instance, id: "estudio"}, deps)

  defp meanwhile(:demoted, deps) do
    member = deps.memberships.search("u-ana", "estudio")
    :ok = deps.memberships.update(%{member | admin: false})
  end

  for {change, error} <- [
        deleted: {:network_deleted, "estudio"},
        suspended: {:network_suspended, "estudio"},
        demoted: {:forbidden, :network_admin}
      ] do
    test "AIK2 the network or its admin #{change} during the test: nothing is kept" do
      deps = world()

      test = fn _ ->
        meanwhile(unquote(change), deps)
        :ok
      end

      assert {:error, unquote(Macro.escape(error))} = save(deps, key(@secret, test))
      assert deps.ai_keys.get("estudio") == nil
      assert changes(deps) == []
    end
  end

  test "AIK1 TN10 a suspended network takes no writes, deleting it deletes the row, and it is not exported" do
    deps = world()
    assert :ok = save(deps)

    {:ok, export} = ExportNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    refute inspect(export) =~ @secret
    refute inspect(export) =~ "wxyz"

    {:ok, _} = SuspendNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert {:error, {:network_suspended, "estudio"}} = save(deps)
    assert {:error, {:network_suspended, "estudio"}} = RemoveNetworkAiKey.run(input(%{}), deps)

    {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert deps.ai_keys.get("estudio") == nil
  end
end
