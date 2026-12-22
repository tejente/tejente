defmodule TejenteWeb.Mcp.CustodyPartsTest do
  # CU18..CU25 (ADR-092): a file above the part size goes up in parts, is sealed in blocks and comes back as a
  # stream, through a real server and the real encrypted vault.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.{RevokeApiKey, UpdateApiKey}
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault
  alias Tejente.Networks.Memberships.Application.RemoveMember
  alias TejenteWeb.{SignedLinks, TransferGate}
  alias TejenteWeb.Test.AuthHelpers
  import TejenteWeb.Test.Memory, only: [peak: 2]

  @all Tejente.Knowledge.Shared.Application.Permissions.permissions()
  @read ~w(knowledge.document.read knowledge.claim.read)

  setup_all do
    real_connections()
    dir = use_disk_vault()
    Map.put(start_server(), :vault_dir, dir)
  end

  setup %{port: port, vault_dir: vault_dir, server: server} do
    network = create_network(unique("par"), areas())
    Process.put(:port, port)
    Process.put(:network, network)

    people = %{
      "muse" => person(network, "root", ["role:partner"], @all),
      "ana" => person(network, "ana", [], @all),
      "reader" => person(network, "eva", [], @read)
    }

    call = fn who, name, args -> call(port, people[who].token, network, name, args) end

    {:ok,
     call: call,
     people: people,
     network: network,
     port: port,
     vault_dir: vault_dir,
     server: server}
  end

  defp person(network, name, roles, permissions) do
    user = AuthHelpers.create_user(["admin"])
    add_member(network, user, name, roles)
    conn = AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, permissions, network)
    token = token(conn)
    %{body: %{"id" => key_id}} = call(Process.get(:port), token, network, "whoami", %{})
    %{user: user, token: token, key_id: key_id}
  end

  defp installation(values) do
    previous = Application.get_env(:tejente_knowledge, :overrides)
    Application.put_env(:tejente_knowledge, :overrides, values)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, :overrides, previous),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)
  end

  defp uuid, do: "req-" <> Base.encode16(:crypto.strong_rand_bytes(8))
  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  defp announce(size, hash, extra \\ %{}) do
    Map.merge(
      %{
        "action" => "deposit",
        "requestId" => uuid(),
        "area" => "projects",
        "name" => "big.bin",
        "size" => size,
        "sha256" => hash
      },
      extra
    )
  end

  # the address of the server: links name its public address, the test one listens on another port
  defp local(url),
    do: String.replace(url, ~r{^https?://[^/]+}, "http://127.0.0.1:#{Process.get(:port)}")

  defp http(method, url, body \\ nil, opts \\ []) do
    url = url |> local() |> String.to_charlist()

    request =
      case {method, body} do
        {m, nil} when m in [:get, :delete] -> {url, []}
        {_, nil} -> {url, [], ~c"application/octet-stream", ""}
        {_, body} -> {url, [], ~c"application/octet-stream", body}
      end

    {:ok, {{_, status, _}, headers, response}} =
      :httpc.request(method, request, [timeout: 120_000], [body_format: :binary] ++ opts)

    {status, response, Map.new(headers, fn {k, v} -> {to_string(k), to_string(v)} end)}
  end

  # One request on a connection of its own, which does not retry: :httpc waits for a `Retry-After` and asks again
  defp once(method, url, body \\ "") do
    uri = URI.parse(local(url))
    {:ok, conn} = Mint.HTTP.connect(:http, "127.0.0.1", uri.port)
    {:ok, conn, ref} = Mint.HTTP.request(conn, method, uri.path, [], body)
    collect(conn, ref, {nil, "", %{}})
  end

  defp collect(conn, ref, {status, body, headers} = acc) do
    receive do
      message ->
        {:ok, conn, responses} = Mint.HTTP.stream(conn, message)

        acc =
          Enum.reduce(responses, acc, fn
            {:status, ^ref, code}, {_, b, h} -> {code, b, h}
            {:headers, ^ref, hs}, {c, b, _} -> {c, b, Map.new(hs)}
            {:data, ^ref, data}, {c, b, h} -> {c, b <> data, h}
            _, acc -> acc
          end)

        if Enum.any?(responses, &match?({:done, ^ref}, &1)) do
          Mint.HTTP.close(conn)
          acc
        else
          collect(conn, ref, acc)
        end
    after
      30_000 -> {status, body, headers}
    end
  end

  defp put_part(link, n, bytes),
    do: http(:put, String.replace(link["partUrl"], "{part}", Integer.to_string(n)), bytes)

  defp complete(link), do: http(:post, link["completeUrl"])

  defp bytes(size, seed \\ 1),
    do: :crypto.strong_rand_bytes(size) |> binary_part(0, size) |> tag(seed)

  defp tag(bytes, _seed), do: bytes

  defp split(bytes, size) do
    for offset <- 0..(byte_size(bytes) - 1)//size,
        do: binary_part(bytes, offset, min(size, byte_size(bytes) - offset))
  end

  # announces `data` in parts of `chunk` and returns the link
  defp link!(call, data, extra \\ %{}) do
    assert %{error?: false, body: link} =
             call.("muse", "custody", announce(byte_size(data), sha(data), extra))

    link
  end

  defp send_parts(link, data, chunk) do
    for {part, n} <- Enum.with_index(split(data, chunk), 1) do
      assert {200, body, _} = put_part(link, n, part)
      assert %{"part" => ^n, "size" => size, "sha256" => hash} = JSON.decode!(body)
      assert size == byte_size(part)
      assert hash == sha(part)
    end
  end

  defp documents(call), do: call.("muse", "custody", %{"action" => "list"}).body["documents"]

  test "CU18 a file above the part size gets a link for parts, one up to it keeps the single link",
       %{call: call} do
    installation(custody_default_bytes: 200_000_000, custody_max_bytes: 200_000_000)

    assert %{error?: false, body: single} =
             call.("muse", "custody", announce(25_000_000, sha("x")))

    assert single["uploadUrl"] =~ "/uploads/"
    assert single["expiresInSeconds"] == 1800
    refute Map.has_key?(single, "partUrl")

    assert %{error?: false, body: link} = call.("muse", "custody", announce(60_000_001, sha("x")))
    refute Map.has_key?(link, "uploadUrl")
    assert link["partSize"] == 25_000_000
    assert link["parts"] == 3
    assert link["expiresInSeconds"] == 7200
    assert link["partMethod"] == "PUT" and link["completeMethod"] == "POST"
    assert link["partUrl"] =~ ~r{/uploads/[^/]+/parts/\{part\}$}
    assert link["completeUrl"] =~ ~r{/uploads/[^/]+/complete$}
    # nothing exists until it is completed
    assert documents(call) == []

    # a part size and a maximum can be chosen
    installation(
      custody_default_bytes: 10_000,
      custody_max_bytes: 10_000,
      custody_chunk_bytes: 4_000
    )

    assert %{body: %{"parts" => 3, "partSize" => 4000}} =
             call.("muse", "custody", announce(10_000, sha("x")))
  end

  test "CU18 the maximum of the installation is still the limit of a file in parts", %{call: call} do
    installation(custody_default_bytes: 50_000_000, custody_max_bytes: 50_000_000)

    assert %{error?: true, body: %{"error" => %{"code" => "file_too_large"}}} =
             call.("muse", "custody", announce(50_000_001, sha("x")))
  end

  test "CU19 CU20 CU21 a file in parts goes up, is kept in blocks and comes back the same", %{
    call: call,
    vault_dir: vault_dir,
    network: network
  } do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 700_000
    )

    data = bytes(2_100_005)
    link = link!(call, data, %{"shareWith" => ["ana"]})
    assert link["parts"] == 4
    send_parts(link, data, 700_000)

    assert {201, body, _} = complete(link)
    assert %{"documentId" => id, "sha256" => hash, "version" => 1} = JSON.decode!(body)
    assert hash == sha(data)

    # stored in blocks, and no part is left
    [bin] = Path.wildcard(Path.join([vault_dir, network, "vault_*.bin"]))
    assert File.read!(bin) |> binary_part(0, 4) == "TJVB"

    refute File.exists?(
             Path.join([
               vault_dir,
               network,
               ".stage",
               Path.basename(link["completeUrl"] |> Path.dirname())
             ])
           )

    assert File.ls!(Path.join([vault_dir, network, ".stage"])) == []

    assert %{body: %{"downloadUrl" => url, "size" => 2_100_005}} =
             call.("ana", "custody", %{"action" => "get", "documentId" => id})

    assert {200, ^data, headers} = http(:get, url)
    assert headers["content-disposition"] =~ "attachment"
    assert headers["content-type"] =~ "application/octet-stream"
    assert headers["x-content-type-options"] == "nosniff"

    assert %{body: %{"downloads" => [%{"actor" => "ana"}]}} =
             call.("ana", "custody", %{"action" => "get", "documentId" => id})
  end

  test "CU19 a part of the wrong size, a missing one and a bad hash are refused, and a part may be sent again",
       %{call: call} do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000
    )

    data = bytes(2_500)
    link = link!(call, data)

    # too short, too long, and a part that is not one
    assert {400, body, _} = put_part(link, 1, binary_part(data, 0, 999))
    assert %{"error" => %{"code" => "size_mismatch"}} = JSON.decode!(body)
    assert {400, _, _} = put_part(link, 1, data)
    assert {404, _, _} = put_part(link, 4, "x")
    assert {404, _, _} = put_part(link, 0, "x")

    # nothing of the failed ones is left, and an incomplete file is refused naming what is missing
    assert {200, _, _} = put_part(link, 1, binary_part(data, 0, 1_000))
    assert {200, _, _} = put_part(link, 3, binary_part(data, 2_000, 500))
    assert {409, body, _} = complete(link)
    assert %{"error" => %{"code" => "parts_missing", "message" => message}} = JSON.decode!(body)
    assert message =~ "Parts 2 of 3"

    # a wrong part: the hash of the whole is not the announced one, and nothing is kept
    assert {200, _, _} = put_part(link, 2, bytes(1_000))
    assert {400, body, _} = complete(link)
    assert %{"error" => %{"code" => "hash_mismatch"}} = JSON.decode!(body)
    assert documents(call) == []

    # sent again as it is, the same link completes
    assert {200, _, _} = put_part(link, 2, binary_part(data, 1_000, 1_000))
    assert {201, body, _} = complete(link)
    assert %{"sha256" => hash} = JSON.decode!(body)
    assert hash == sha(data)
  end

  test "CU19 two members who choose the same requestId do not share parts or the result", %{
    call: call
  } do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000
    )

    one = bytes(1_500)
    other = bytes(1_500)
    request = uuid()

    link = fn who, data ->
      assert %{error?: false, body: link} =
               call.(who, "custody", announce(1_500, sha(data), %{"requestId" => request}))

      link
    end

    mine = link.("muse", one)
    theirs = link.("ana", other)
    refute mine["completeUrl"] == theirs["completeUrl"]

    send_parts(mine, one, 1_000)
    send_parts(theirs, other, 1_000)
    assert {201, a, _} = complete(mine)
    assert {201, b, _} = complete(theirs)
    assert JSON.decode!(a)["sha256"] == sha(one)
    assert JSON.decode!(b)["sha256"] == sha(other)
    refute JSON.decode!(a)["documentId"] == JSON.decode!(b)["documentId"]
  end

  test "CU19 parts repeated or in another order are not the file", %{call: call} do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000
    )

    data = bytes(2_000)
    link = link!(call, data)
    [one, two] = split(data, 1_000)

    assert {200, _, _} = put_part(link, 1, two)
    assert {200, _, _} = put_part(link, 2, one)
    assert {400, _, _} = complete(link)

    assert {200, _, _} = put_part(link, 1, one)
    assert {200, _, _} = put_part(link, 2, one)
    assert {400, _, _} = complete(link)
    assert documents(call) == []
  end

  test "CU19 completing twice leaves one document, and twice at once too", %{call: call} do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 100_000,
      custody_concurrent_transfers: 5
    )

    data = bytes(450_000)
    link = link!(call, data)
    send_parts(link, data, 100_000)

    assert {201, first, _} = complete(link)
    assert {200, again, _} = complete(link)
    assert JSON.decode!(first) == JSON.decode!(again)
    assert [%{"documentId" => id}] = documents(call)
    assert JSON.decode!(first)["documentId"] == id
    # the parts are gone: another part is refused
    assert {409, _, _} = put_part(link, 1, binary_part(data, 0, 100_000))

    # at once
    data = bytes(450_000)
    link = link!(call, data)
    send_parts(link, data, 100_000)

    port = Process.get(:port)

    results =
      for _ <- 1..3 do
        Task.async(fn ->
          Process.put(:port, port)
          complete(link)
        end)
      end

    statuses = results |> Task.await_many(60_000) |> Enum.map(&elem(&1, 0))
    assert Enum.count(statuses, &(&1 == 201)) == 1
    assert Enum.all?(statuses, &(&1 in [200, 201, 409]))
    assert length(documents(call)) == 2
  end

  # a body that is sent with no Content-Length, in pieces of at most 1,000,000 bytes
  defp chunked(data) do
    pieces = split(data, 1_000_000)

    {:chunkify,
     fn
       [] -> :eof
       [piece | rest] -> {:ok, piece, rest}
     end, pieces}
  end

  test "a part sent without a Content-Length is accepted when it has the size announced and refused when it has not",
       %{call: call} do
    # CU19: the exact size of the part, and a multiple of what is read at a time, ends with `{:more, ...}`
    installation(
      custody_default_bytes: 10_000_000,
      custody_max_bytes: 10_000_000,
      custody_chunk_bytes: 2_000_000
    )

    data = bytes(5_000_000)
    link = link!(call, data)
    [one, two, three] = split(data, 2_000_000)

    assert {200, _, _} = http(:put, String.replace(link["partUrl"], "{part}", "1"), chunked(one))
    assert {200, _, _} = http(:put, String.replace(link["partUrl"], "{part}", "2"), chunked(two))

    assert {200, _, _} =
             http(:put, String.replace(link["partUrl"], "{part}", "3"), chunked(three))

    assert {201, _, _} = complete(link)

    # one byte more, one byte less, and a part that is empty
    data = bytes(3_000_000)
    link = link!(call, data)
    [one, two] = split(data, 2_000_000)
    url = fn n -> String.replace(link["partUrl"], "{part}", Integer.to_string(n)) end
    assert {400, body, _} = http(:put, url.(1), chunked(one <> "x"))
    assert %{"error" => %{"code" => "size_mismatch"}} = JSON.decode!(body)
    assert {400, _, _} = http(:put, url.(1), chunked(binary_part(one, 0, 1_999_999)))
    assert {400, _, _} = http(:put, url.(2), chunked(<<>>))
    assert {200, _, _} = http(:put, url.(1), chunked(one))
    assert {200, _, _} = http(:put, url.(2), chunked(two))
    assert {201, _, _} = complete(link)
  end

  test "CU22 above the limit of large transfers a part, a completion and a large download answer busy",
       %{call: call} do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 100_000,
      custody_concurrent_transfers: 1
    )

    data = bytes(250_000)
    link = link!(call, data)
    {holder, release} = hold_gate()

    part = String.replace(link["partUrl"], "{part}", "1")
    assert {503, body, headers} = once("PUT", part, binary_part(data, 0, 100_000))
    assert %{"error" => %{"code" => "busy", "message" => message}} = JSON.decode!(body)
    assert message =~ "retry"
    assert headers["retry-after"] == "5"
    assert {503, _, _} = once("POST", link["completeUrl"])
    release.()
    Task.await(holder)

    send_parts(link, data, 100_000)
    assert {201, body, _} = complete(link)
    %{"documentId" => id} = JSON.decode!(body)

    # a download of a file that is not above the part size is not a large transfer
    %{body: %{"documentId" => small}} =
      call.("muse", "custody", %{
        "action" => "deposit",
        "requestId" => uuid(),
        "area" => "projects",
        "file" => %{
          "content" => Base.encode64(<<0, 1, 2, 250>>),
          "name" => "t.bin",
          "mediaType" => "application/octet-stream"
        }
      })

    %{body: %{"downloadUrl" => url}} =
      call.("muse", "custody", %{"action" => "get", "documentId" => id})

    %{body: %{"downloadUrl" => small_url}} =
      call.("muse", "custody", %{"action" => "get", "documentId" => small})

    {holder, release} = hold_gate()
    assert {503, body, %{"retry-after" => "5"}} = once("GET", url)
    assert %{"error" => %{"code" => "busy"}} = JSON.decode!(body)
    assert {200, <<0, 1, 2, 250>>, _} = http(:get, small_url)

    # the download that did not start was not recorded
    assert %{body: %{"downloads" => [_]}} =
             call.("muse", "custody", %{"action" => "get", "documentId" => small})

    assert %{body: %{"downloads" => []}} =
             call.("muse", "custody", %{"action" => "get", "documentId" => id})

    release.()
    Task.await(holder)
    assert {200, ^data, _} = http(:get, url)

    # and the place is given back: nobody holds it now
    assert TransferGate.run(fn -> :free end) == :free
  end

  # takes the only place of the gate until `release` is called
  defp hold_gate do
    parent = self()

    task =
      Task.async(fn ->
        TransferGate.run(fn ->
          send(parent, :held)

          receive do
            :release -> :ok
          after
            30_000 -> :timeout
          end
        end)
      end)

    assert_receive :held, 5_000
    {task, fn -> send(task.pid, :release) end}
  end

  test "CU22 a transfer that dies gives its place back" do
    installation(custody_concurrent_transfers: 1)
    {:ok, pid} = Task.start(fn -> TransferGate.run(fn -> Process.sleep(:infinity) end) end)
    Process.sleep(50)
    assert TransferGate.run(fn -> :free end) == :busy
    Process.exit(pid, :kill)
    Process.sleep(50)
    assert TransferGate.run(fn -> :free end) == :free
  end

  test "CU23 the parts of a link that ended are removed, when a part starts and by the process of custody",
       %{call: call, vault_dir: vault_dir, network: network} do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000
    )

    old = bytes(2_000)
    old_link = link!(call, old)
    assert {200, _, _} = put_part(old_link, 1, binary_part(old, 0, 1_000))
    stage = Path.join([vault_dir, network, ".stage"])
    [old_id] = File.ls!(stage)

    # the link ended long ago
    ago = System.os_time(:second) - 100_000
    File.touch!(Path.join(stage, old_id), ago)
    File.touch!(Path.join([stage, old_id, "1.part"]), ago)

    fresh = bytes(2_000)
    fresh_link = link!(call, fresh)
    assert {200, _, _} = put_part(fresh_link, 1, binary_part(fresh, 0, 1_000))
    assert File.ls!(stage) |> Enum.reject(&(&1 == old_id)) |> length() == 1
    refute File.exists?(Path.join(stage, old_id))

    # the same by the periodic process
    ghost = Path.join([stage, "g" <> String.duplicate("z", 30)])
    File.mkdir_p!(ghost)
    File.touch!(ghost, ago)
    {:ok, config, _} = TejenteWeb.Composition.load_config(network)
    deps = TejenteWeb.Composition.deps(network, config, caller: %{actor: "root"})

    assert {:ok, %{staged: ["g" <> _]}} =
             Tejente.Knowledge.Documents.Application.ExpireDocuments.run(deps)
  end

  test "CU23 a link of parts that has expired serves nothing, and the link of another kind is no link of parts",
       %{call: call, network: network} do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000
    )

    data = bytes(2_000)
    link = link!(call, data)
    previous = Application.get_env(:tejente_web, SignedLinks)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, SignedLinks, previous),
        else: Application.delete_env(:tejente_web, SignedLinks)
    end)

    token = link["completeUrl"] |> Path.dirname() |> Path.basename()
    # the token of a link of parts is no upload link, and the other way round
    assert {403, _, _} = http(:put, "http://x/n/#{network}/uploads/#{token}", data)

    assert {404, _, _} = http(:put, String.replace(link["partUrl"], "{part}", "1x"), "x")

    Application.put_env(:tejente_web, SignedLinks, chunked_seconds: 0)
    Process.sleep(20)
    assert {403, body, _} = put_part(link, 1, binary_part(data, 0, 1_000))
    assert %{"error" => %{"code" => "invalid_link"}} = JSON.decode!(body)
    assert {403, _, _} = complete(link)
  end

  test "CU23 a disk without room answers a clear error and leaves nothing of the failed part", %{
    call: call,
    vault_dir: vault_dir,
    network: network
  } do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_500_000
    )

    data = bytes(3_000_000)
    link = link!(call, data)
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    {:ok, used} = Agent.start_link(fn -> 0 end)

    full = fn io, data ->
      total =
        Agent.get_and_update(used, &{&1 + IO.iodata_length(data), &1 + IO.iodata_length(data)})

      if total > 1_000_000, do: {:error, :enospc}, else: :file.write(io, data)
    end

    Application.put_env(:tejente_knowledge, DiskVault, Keyword.put(previous, :write, full))
    on_exit(fn -> Application.put_env(:tejente_knowledge, DiskVault, previous) end)

    assert {507, body, _} = put_part(link, 1, binary_part(data, 0, 1_500_000))

    assert %{"error" => %{"code" => "insufficient_storage", "message" => message}} =
             JSON.decode!(body)

    assert message =~ "room"
    stage = Path.join([vault_dir, network, ".stage"])
    assert Path.wildcard(Path.join(stage, "**/*")) |> Enum.filter(&File.regular?/1) == []

    # the room is back: the same part goes in
    Application.put_env(:tejente_knowledge, DiskVault, previous)
    assert {200, _, _} = put_part(link, 1, binary_part(data, 0, 1_500_000))
  end

  test "CU24 a link of parts stops with the person removed, the key revoked or the permission lost",
       %{
         call: call,
         people: people,
         network: network
       } do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000
    )

    data = bytes(2_000)

    link = fn who ->
      assert %{error?: false, body: link} =
               call.(who, "custody", announce(2_000, sha(data)))

      link
    end

    ok? = fn link -> match?({200, _, _}, put_part(link, 1, binary_part(data, 0, 1_000))) end

    # the key loses the permission to write documents
    mine = link.("ana")
    assert ok?.(mine)
    :ok = update_key(people["ana"], @read)
    assert {403, body, _} = put_part(mine, 1, binary_part(data, 0, 1_000))
    assert %{"error" => %{"code" => "forbidden"}} = JSON.decode!(body)
    assert {403, _, _} = complete(mine)
    :ok = update_key(people["ana"], @all)
    assert ok?.(mine)

    # the key is revoked
    :ok = RevokeApiKey.run(%{id: people["ana"].key_id, actor: people["ana"].user.actor})
    assert {403, body, _} = put_part(mine, 1, binary_part(data, 0, 1_000))
    assert %{"error" => %{"code" => "invalid_link"}} = JSON.decode!(body)
    assert {403, _, _} = complete(mine)

    # the person leaves the network
    theirs = link.("muse")
    assert ok?.(theirs)
    admin = AuthHelpers.create_user(["admin"])
    add_member(network, admin, "boss", [], true)
    :ok = RemoveMember.run(%{actor: admin.actor, network: network, actor_id: "root"})
    assert {403, _, _} = put_part(theirs, 1, binary_part(data, 0, 1_000))
    assert {403, _, _} = complete(theirs)
  end

  defp update_key(person, permissions) do
    case UpdateApiKey.run(%{
           id: person.key_id,
           permissions: permissions,
           actor: person.user.actor
         }) do
      :ok -> :ok
      {:ok, _} -> :ok
    end
  end

  test "CU24 the area is checked again: a limit that went down refuses the next part", %{
    call: call
  } do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000
    )

    data = bytes(3_000)
    link = link!(call, data)
    assert {200, _, _} = put_part(link, 1, binary_part(data, 0, 1_000))

    installation(
      custody_default_bytes: 2_000,
      custody_max_bytes: 2_000,
      custody_chunk_bytes: 1_000
    )

    assert {413, body, _} = put_part(link, 2, binary_part(data, 1_000, 1_000))
    assert %{"error" => %{"code" => "file_too_large"}} = JSON.decode!(body)
    assert {413, _, _} = complete(link)
  end

  test "CU25 the export of the network and ingest of a document by id with a file stored in blocks",
       %{call: call, network: network} do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000,
      ingest_max_bytes: 1_500
    )

    # a text in blocks that ingest reads, and one above what it reads
    text = "# Plan\n\n" <> String.duplicate("Build custody first. ", 80)
    small = "# Plan\n\nBuild custody first.\n"

    upload = fn content, name ->
      assert %{body: link} =
               call.(
                 "muse",
                 "custody",
                 announce(byte_size(content), sha(content), %{"name" => name})
               )

      if link["partUrl"] do
        send_parts(link, content, 1_000)
        {201, body, _} = complete(link)
        JSON.decode!(body)
      else
        {201, body, _} = http(:put, link["uploadUrl"], content)
        JSON.decode!(body)
      end
    end

    big = upload.(text, "big.md")
    assert byte_size(text) > 1_500
    assert %{"documentId" => big_id} = big

    claims = [
      %{
        "text" => "Build custody first.",
        "excerpt" => "Build custody first.",
        "excerptFingerprint" => sha("Build custody first.")
      }
    ]

    assert %{
             error?: true,
             body: %{"error" => %{"code" => "file_too_large", "message" => message}}
           } =
             call.("muse", "ingest", %{
               "requestId" => uuid(),
               "area" => "projects",
               "documentId" => big_id,
               "mode" => "pre_extracted",
               "claims" => claims
             })

    assert message =~ "1500 bytes"

    # a file of blocks that ingest does read: it opens as a whole, and works as before
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 10,
      ingest_max_bytes: 1_500
    )

    assert %{body: link} =
             call.(
               "muse",
               "custody",
               announce(byte_size(small), sha(small), %{"name" => "small.md"})
             )

    send_parts(link, small, 10)
    {201, body, _} = complete(link)
    %{"documentId" => small_id} = JSON.decode!(body)

    assert %{error?: false, body: %{"status" => "queued"}} =
             call.("muse", "ingest", %{
               "requestId" => uuid(),
               "area" => "projects",
               "documentId" => small_id,
               "mode" => "pre_extracted",
               "claims" => claims
             })

    # the export of the network holds the configuration only, whatever the vault keeps
    {:ok, export} =
      Tejente.Networks.Networks.Application.ExportNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: network
      })

    assert is_map(export)
    refute JSON.encode!(export) =~ "vault_"
    refute JSON.encode!(export) =~ big_id
  end

  # -- memory and size ------------------------------------------------------------------
  # what the server holds is measured (`Memory`), not the whole VM: it failed once for what was not the server

  defp part_bytes(index, chunk) do
    :crypto.hash(:sha512, <<index::64>>)
    |> :binary.copy(div(chunk, 64) + 1)
    |> binary_part(0, chunk)
  end

  # the parts of a file of `size` bytes, made one at a time
  defp pieces(size, chunk),
    do:
      Stream.unfold(0, fn
        offset when offset >= size -> nil
        offset -> {part_bytes(div(offset, chunk), min(chunk, size - offset)), offset + chunk}
      end)

  defp round_trip(call, size, chunk) do
    hash =
      pieces(size, chunk)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()
      |> then(&("sha256:" <> Base.encode16(&1, case: :lower)))

    assert %{error?: false, body: link} = call.("muse", "custody", announce(size, hash))
    assert link["parts"] == div(size + chunk - 1, chunk)

    for {part, n} <- Stream.with_index(pieces(size, chunk), 1),
        do: assert({200, _, _} = put_part(link, n, part))

    assert {201, body, _} = complete(link)
    assert %{"documentId" => id, "sha256" => ^hash} = JSON.decode!(body)

    assert %{body: %{"downloadUrl" => url, "size" => ^size}} =
             call.("muse", "custody", %{"action" => "get", "documentId" => id})

    path = Path.join(System.tmp_dir!(), "download-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm(path) end)

    assert {:ok, :saved_to_file} =
             :httpc.request(:get, {String.to_charlist(local(url)), []}, [timeout: 300_000],
               stream: String.to_charlist(path)
             )

    got =
      path
      |> File.stream!(1_000_000)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    assert "sha256:" <> Base.encode16(got, case: :lower) == hash
    assert File.stat!(path).size == size
    File.rm!(path)
    id
  end

  # the size of a part in this test, the one of a server by default: the bounds are told in parts of it
  @measured_part 25_000_000

  @tag timeout: 300_000
  test "CU18 CU21 a file above 100 MB goes up and down with the same sha256, and what it needs does not grow with its size",
       %{call: call, server: server} do
    installation(
      custody_default_bytes: 200_000_000,
      custody_max_bytes: 200_000_000,
      custody_chunk_bytes: @measured_part,
      custody_concurrent_transfers: 2
    )

    {_, small} = peak([server], fn -> round_trip(call, 30_000_000, @measured_part) end)
    {_, large} = peak([server], fn -> round_trip(call, 105_000_000, @measured_part) end)

    IO.puts(
      "\n  peak memory of the server above its baseline: 30 MB file #{div(small, 1_000)} kB, 105 MB file #{div(large, 1_000)} kB"
    )

    # What is guaranteed: a server holds neither a part nor the file whole. What it holds otherwise are
    # buffers, whose size depends on the system (about 7 MB on macOS and 10 MB on Linux), not on the part;
    # so the part is made large and the bounds are told in it. A part held whole is at least a part above
    # the buffers, over the first bound; a file held whole is over both.
    assert large < @measured_part
    assert large < small + div(@measured_part, 4)
  end
end
