defmodule TejenteWeb.Mcp.StorageLimitTest do
  # OR10, OR11 (ADR-121): a network born from open registration keeps files up to the limit of the instance, through
  # a real server and the vault on disk. One made by the instance keeps them as always.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.EctoStorageLedger
  alias Tejente.Networks.Networks.Domain.Registration
  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoRegistrationRepository
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias TejenteWeb.Test.AuthHelpers

  setup_all do
    real_connections()
    dir = use_disk_vault()
    Map.put(start_server(), :vault_dir, dir)
  end

  setup do
    put_env(EctoStorageLedger, limit: {TejenteWeb.OpenRegistration, :storage_limit})

    put_env(:overrides,
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 400_000
    )

    :ok = EctoRegistrationRepository.save(%Registration{storage_mb: 1})
    on_exit(fn -> Repo.query!("DELETE FROM networks.registration") end)
    :ok
  end

  defp put_env(key, value) do
    previous = Application.get_env(:tejente_knowledge, key)
    Application.put_env(:tejente_knowledge, key, value)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, key, previous),
        else: Application.delete_env(:tejente_knowledge, key)
    end)
  end

  defp network(origin) do
    network = create_network(unique("lim"), areas())
    Repo.query!("UPDATE networks.networks SET origin = $2 WHERE id = $1", [network, origin])
    network
  end

  defp caller_of(port, network) do
    user = AuthHelpers.create_user()
    add_member(network, user, "root", ["role:partner"])

    token =
      Plug.Test.conn(:get, "/")
      |> AuthHelpers.with_api_key_of(user, member_permissions(), network)
      |> token()

    &call(port, token, network, "custody", &1)
  end

  defp announce(call, data) do
    call.(%{
      "action" => "deposit",
      "requestId" => "req-" <> Base.encode16(:crypto.strong_rand_bytes(8)),
      "area" => "projects",
      "name" => "big.bin",
      "size" => byte_size(data),
      "sha256" => "sha256:" <> Base.encode16(:crypto.hash(:sha256, data), case: :lower)
    })
  end

  defp send_to(port, method, url, body) do
    url = String.replace(url, ~r{^https?://[^/]+}, "http://127.0.0.1:#{port}")
    request = {String.to_charlist(url), [], ~c"application/octet-stream", body}

    {:ok, {{_, status, _}, _, response}} =
      :httpc.request(method, request, [timeout: 30_000], body_format: :binary)

    {status, JSON.decode!(response)}
  end

  defp part(port, link, n, data),
    do: send_to(port, :put, String.replace(link["partUrl"], "{part}", to_string(n)), data)

  defp bytes(size), do: :crypto.strong_rand_bytes(size)

  defp files(dir, network),
    do:
      Path.wildcard(Path.join([dir, network, "**"]), match_dot: true)
      |> Enum.filter(&File.regular?/1)

  test "OR10 past the limit no link, no part and no file, and nothing is left", %{
    port: port,
    vault_dir: dir
  } do
    network = network("open")
    call = caller_of(port, network)

    # two uploads that fit one by one, announced before either takes any room
    one = bytes(300_000)
    big = bytes(800_000)
    %{body: single} = announce(call, one)
    %{body: parts} = announce(call, big)

    assert {201, %{"documentId" => id}} = send_to(port, :put, single["uploadUrl"], one)
    kept = files(dir, network)

    assert {507, %{"error" => %{"code" => "storage_full", "message" => message}}} =
             part(port, parts, 1, binary_part(big, 0, 400_000))

    assert message =~ "at most 1 MB"
    assert files(dir, network) == kept

    assert %{error?: true, body: %{"error" => %{"code" => "storage_full"}}} =
             announce(call, bytes(710_000))

    # the room of a retired document is free again, and the same link goes on
    assert %{error?: false} =
             call.(%{"action" => "retire", "documentId" => id, "requestId" => "req-retire-0001"})

    assert {200, _} = part(port, parts, 1, binary_part(big, 0, 400_000))
    assert {200, _} = part(port, parts, 2, binary_part(big, 400_000, 400_000))

    # the parts count while they wait
    assert %{error?: true} = announce(call, bytes(300_000))
    assert {201, %{"documentId" => _}} = send_to(port, :post, parts["completeUrl"], "")
    # the same completion again answers the same
    assert {200, %{"documentId" => _}} = send_to(port, :post, parts["completeUrl"], "")
    assert %{error?: true} = announce(call, bytes(300_000))
    assert %{error?: false} = announce(call, bytes(150_000))
  end

  test "OR10 a file whose room went before it arrived leaves nothing", %{
    port: port,
    vault_dir: dir
  } do
    network = network("open")
    call = caller_of(port, network)
    [one, two] = [bytes(399_000), bytes(399_000)]
    three = bytes(399_000)
    links = for data <- [one, two, three], do: announce(call, data).body["uploadUrl"]

    answers =
      Enum.zip(links, [one, two, three])
      |> Task.async_stream(fn {url, data} -> send_to(port, :put, url, data) end, timeout: 30_000)
      |> Enum.map(fn {:ok, {status, _}} -> status end)

    assert Enum.sort(answers) == [201, 201, 507]
    assert length(call.(%{"action" => "list"}).body["documents"]) == 2
    assert dir |> files(network) |> Enum.count(&String.ends_with?(&1, ".bin")) == 2
  end

  test "OR10 a network made by the instance has no limit and notes nothing", %{port: port} do
    network = network("instance")
    call = caller_of(port, network)

    for _ <- 1..4 do
      data = bytes(399_000)
      assert {201, _} = send_to(port, :put, announce(call, data).body["uploadUrl"], data)
    end

    assert %{rows: [[0]]} =
             Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
               "SELECT count(*) FROM knowledge.storage_ledger WHERE network_id = $1",
               [network]
             )
  end
end
