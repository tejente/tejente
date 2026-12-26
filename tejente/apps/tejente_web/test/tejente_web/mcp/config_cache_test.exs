defmodule TejenteWeb.Mcp.ConfigCacheTest do
  # MC38 (ADR-126): the configuration a network's streams and webhooks share.
  use ExUnit.Case, async: false

  alias TejenteWeb.Mcp.ConfigCache

  setup do
    before = Application.fetch_env(:tejente_web, :events_config_ms)
    lifetime(60_000)

    on_exit(fn ->
      case before do
        {:ok, ms} -> lifetime(ms)
        :error -> Application.delete_env(:tejente_web, :events_config_ms)
      end
    end)

    {:ok, network: "cache-" <> Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)}
  end

  defp lifetime(ms), do: Application.put_env(:tejente_web, :events_config_ms, ms)

  # a load that answers `answer` and tells the test it ran
  defp loader(answer) do
    test = self()

    fn network ->
      send(test, {:load, network})
      answer
    end
  end

  defp loaded?(network) do
    receive do
      {:load, ^network} -> true
    after
      0 -> false
    end
  end

  test "MC38 an entry within its age answers without a load", %{network: network} do
    assert ConfigCache.fetch(network, loader({:ok, :first, :active})) == {:ok, :first, :active}
    assert loaded?(network)

    assert ConfigCache.fetch(network, loader({:ok, :second, :active})) == {:ok, :first, :active}
    refute loaded?(network)
  end

  test "MC38 a failed load is not stored", %{network: network} do
    assert ConfigCache.fetch(network, loader({:error, :invalid})) == {:error, :invalid}
    assert ConfigCache.fetch(network, loader({:ok, :then, :active})) == {:ok, :then, :active}
    assert loaded?(network)
  end

  test "MC38 an entry past its age is not used when the load fails", %{network: network} do
    ConfigCache.fetch(network, loader({:ok, :old, :active}))
    lifetime(0)

    assert ConfigCache.fetch(network, loader({:error, :invalid})) == {:error, :invalid}
    assert_raise RuntimeError, fn -> ConfigCache.fetch(network, fn _ -> raise "silent" end) end
  end

  test "MC38 the age counts from before the load", %{network: network} do
    lifetime(100)

    slow = fn _ ->
      Process.sleep(150)
      {:ok, :slow, :active}
    end

    ConfigCache.fetch(network, slow)
    assert ConfigCache.fetch(network, loader({:ok, :next, :active})) == {:ok, :next, :active}
  end

  test "MC38 entries nobody uses are removed", %{network: network} do
    ConfigCache.fetch(network, loader({:ok, :unused, :active}))
    lifetime(0)
    Process.sleep(5)
    send(ConfigCache, :sweep)
    :sys.get_state(ConfigCache)

    assert :ets.lookup(ConfigCache, network) == []
  end
end
