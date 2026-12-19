defmodule Tejente.Networks.NetworkTest do
  use ExUnit.Case, async: true

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  alias Tejente.NetworksContracts.{
    NetworkCreated,
    NetworkDeleted,
    NetworkResumed,
    NetworkSuspended
  }

  describe "TN5 network lifecycle (state machine only)" do
    test "a network id is a lowercase slug" do
      assert {:ok, %NetworkId{value: "acme"}} = NetworkId.new(" acme ")
      assert {:ok, _} = NetworkId.new("globex-2")

      for bad <- ["", "Acme", "a b", "-acme", String.duplicate("a", 64), 3],
          do: assert({:error, {:invalid, NetworkId, _}} = NetworkId.new(bad), inspect(bad))
    end

    test "creating a network makes it active and emits NetworkCreated" do
      assert {%Network{id: %NetworkId{value: "acme"}, name: "Acme", status: :active},
              [%NetworkCreated{network_id: "acme", name: "Acme"}]} =
               Network.create(NetworkId.new!("acme"), "Acme")
    end

    test "an active network is suspended and resumed; repeating is a no-op" do
      {network, _} = Network.create(NetworkId.new!("acme"), "Acme")

      assert {:ok, {suspended, [%NetworkSuspended{network_id: "acme"}]}} =
               Network.suspend(network)

      assert suspended.status == :suspended
      assert {:ok, {^suspended, []}} = Network.suspend(suspended)
      assert {:ok, {resumed, [%NetworkResumed{network_id: "acme"}]}} = Network.resume(suspended)
      assert resumed.status == :active
      assert {:ok, {^resumed, []}} = Network.resume(resumed)
    end

    test "a deleted network cannot change any more" do
      {network, _} = Network.create(NetworkId.new!("acme"), "Acme")
      assert {:ok, {deleted, [%NetworkDeleted{network_id: "acme"}]}} = Network.delete(network)
      assert deleted.status == :deleted
      assert {:ok, {^deleted, []}} = Network.delete(deleted)
      assert {:error, {:network_deleted, "acme"}} = Network.suspend(deleted)
      assert {:error, {:network_deleted, "acme"}} = Network.resume(deleted)
    end

    test "only an active network accepts writes; reads are allowed unless deleted" do
      {active, _} = Network.create(NetworkId.new!("acme"), "Acme")
      {:ok, {suspended, _}} = Network.suspend(active)
      {:ok, {deleted, _}} = Network.delete(active)
      assert Network.writable?(active) and Network.readable?(active)
      refute Network.writable?(suspended)
      assert Network.readable?(suspended)
      refute Network.writable?(deleted) or Network.readable?(deleted)
    end

    test "restore and to_primitives round-trip" do
      {network, _} = Network.create(NetworkId.new!("acme"), "Acme")
      assert network |> Network.to_primitives() |> Network.restore() == network
    end
  end
end
