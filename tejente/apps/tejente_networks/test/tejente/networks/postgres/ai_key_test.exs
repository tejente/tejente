defmodule Tejente.Networks.Postgres.AiKeyTest do
  # AIK1: the row of the OpenRouter key of a network and its cipher, as in production.
  use Tejente.Networks.Test.DataCase, async: false

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}
  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository, as: Networks
  alias Tejente.Networks.Settings.Domain.AiKey
  alias Tejente.Networks.Settings.Infrastructure.{NetworkAiKeyCipher, NetworkMailCipher}
  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiKeyRepository, as: Keys

  @moduletag :postgres
  @revision ~U[2026-12-24 10:00:00.000001Z]
  @plain "sk-or-v1-0123456789abcdef-wxyz"

  defp key(attrs \\ %{}) do
    struct!(
      %AiKey{
        network_id: "estudio",
        secret: NetworkAiKeyCipher.encrypt("estudio", @plain),
        last4: "wxyz",
        updated_at: @revision
      },
      attrs
    )
  end

  test "AIK1 one row per network, replaced on save, deleted by network" do
    assert Keys.get("estudio") == nil
    assert :ok = Keys.save(key())
    assert :ok = Keys.save(key(%{last4: "stuv"}))
    assert %AiKey{last4: "stuv", updated_at: @revision} = Keys.get("estudio")
    assert Keys.get("taller") == nil
    assert :ok = Keys.delete("estudio")
    assert Keys.get("estudio") == nil
  end

  test "AIK6 the demand stays when the network is saved again, and says which networks have a key" do
    id = NetworkId.new!("estudio")
    {network, _} = Network.create(id, "Estudio")
    :ok = Networks.save(network)
    refute Networks.search(id).own_ai_key_required
    :ok = Networks.require_ai_key(id, true)
    :ok = Networks.save(%{network | name: "Otro"})
    assert %{name: "Otro", own_ai_key_required: true} = Networks.search(id)
    :ok = Networks.require_ai_key(id, false)
    refute Networks.search(id).own_ai_key_required

    assert Keys.networks() == []
    :ok = Keys.save(key())
    assert Keys.networks() == ["estudio"]
  end

  test "AIK4 the failure is kept for the key that failed and a save forgets it" do
    :ok = Keys.save(key())
    :ok = Keys.mark_failed("estudio", DateTime.add(@revision, -1), @revision, "no_credit")
    assert %{failure: nil} = Keys.get("estudio")
    :ok = Keys.mark_failed("estudio", @revision, @revision, "no_credit")
    assert %{failure: "no_credit", failed_at: @revision} = Keys.get("estudio")
    assert Keys.failing() == ["estudio"]

    # the same reason again writes nothing: it keeps when it began
    :ok = Keys.mark_failed("estudio", @revision, DateTime.add(@revision, 60), "no_credit")
    assert %{failed_at: @revision} = Keys.get("estudio")

    :ok = Keys.clear_failure("estudio", @revision)
    assert %{failure: nil, failed_at: nil} = Keys.get("estudio")
    assert Keys.failing() == []
    :ok = Keys.mark_failed("estudio", @revision, @revision, "no_credit")
    :ok = Keys.save(key())
    assert %{failure: nil} = Keys.get("estudio")
  end

  test "AIK1 the column holds no plain key and it opens only for its network, its use and its server" do
    :ok = Keys.save(key())

    %{rows: [[stored]]} =
      Repo.query!("SELECT secret FROM networks.ai_keys WHERE network_id = 'estudio'")

    refute stored =~ @plain
    assert {:ok, @plain} = NetworkAiKeyCipher.decrypt("estudio", stored)
    assert :error = NetworkAiKeyCipher.decrypt("taller", stored)
    assert :error = NetworkMailCipher.decrypt("estudio", stored)

    previous = Application.fetch_env!(:tejente_networks, NetworkAiKeyCipher)

    Application.put_env(:tejente_networks, NetworkAiKeyCipher,
      key: Base.encode64(:binary.copy("k", 32))
    )

    on_exit(fn -> Application.put_env(:tejente_networks, NetworkAiKeyCipher, previous) end)
    assert :error = NetworkAiKeyCipher.decrypt("estudio", stored)
  end
end
