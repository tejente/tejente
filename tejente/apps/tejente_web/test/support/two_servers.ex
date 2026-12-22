defmodule TejenteWeb.Test.TwoServers do
  @moduledoc """
  CU31, CU32 (ADR-105): two servers on one database and one bucket, over HTTP. The module that uses it says
  with `store/0` which S3 it is (the stub or a real server). This VM is one server; the other is a VM of its
  own (`Instance`), with its own `TransferGate` and local folders.
  """

  defmacro __using__(_opts) do
    quote do
      import TejenteWeb.Test.McpHelpers
      alias TejenteWeb.Test.{Instance, TwoServers}

      setup_all do
        real_connections()
        TejenteWeb.Test.McpHelpers.start_server()
      end

      setup %{port: port} do
        TwoServers.setup(port, store())
      end

      test "CU32 parts sent to two servers, completed on one, are downloaded from the other", w do
        TwoServers.round_trip(w)
      end

      test "CU31 while one server completes, the other answers completing; one document", w do
        TwoServers.at_once(w)
      end

      test "CU31 a completion that was taken over on another server does not finish", w do
        TwoServers.taken_over(w)
      end

      test "CU31 the claim of a server that was killed expires and the upload is completed", w do
        TwoServers.killed(w)
      end

      test "AD9 retiring a document removes the parts of its unfinished new version from the bucket",
           w do
        TwoServers.retired(w)
      end
    end
  end

  import ExUnit.Assertions
  import ExUnit.Callbacks
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, Repo, S3, S3Vault}
  alias TejenteWeb.Test.{AuthHelpers, Instance}

  @all Tejente.Knowledge.Shared.Application.Permissions.permissions()
  @part 1_000_000

  def setup(port, s3) do
    base = Path.join(System.tmp_dir!(), "two-#{System.unique_integer([:positive])}")
    hold = Path.join(base, "hold")
    File.mkdir_p!(hold)
    on_exit(fn -> File.rm_rf!(base) end)

    keys = [
      {:tejente_knowledge, DiskVault},
      {:tejente_knowledge, S3Vault},
      {:tejente_knowledge, :overrides},
      {:tejente_web, TejenteWeb.Composition}
    ]

    before = for {app, key} <- keys, do: {app, key, Application.get_env(app, key)}
    on_exit(fn -> Enum.each(before, &restore/1) end)

    # no folder of the disk vault: only the master key
    Application.put_env(:tejente_knowledge, DiskVault, key: :binary.copy(<<7>>, 32))
    here = Path.join(base, "one")
    there = Path.join(base, "two")
    Application.put_env(:tejente_knowledge, S3Vault, s3: s3, scratch: here)

    Application.put_env(:tejente_knowledge, :overrides,
      custody_default_bytes: 50_000_000,
      custody_max_bytes: 50_000_000,
      custody_chunk_bytes: @part,
      custody_concurrent_transfers: 5,
      custody_claim_seconds: 5
    )

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      Keyword.put(
        Application.get_env(:tejente_web, TejenteWeb.Composition, []),
        :vault,
        S3Vault
      )
    )

    other =
      Instance.start([
        {:tejente_knowledge, S3Vault,
         s3: %{s3 | request: &Instance.held_request/4}, scratch: there},
        {:tejente_web, :test_hold, hold}
      ])

    on_exit(fn -> Instance.stop(other) end)

    network = create_network(unique("two"), areas())
    user = AuthHelpers.create_user(["admin"])
    add_member(network, user, "root", ["role:partner"])
    conn = AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, @all, network)

    {:ok,
     network: network,
     token: token(conn),
     one: port,
     two: other.port,
     other: other,
     s3: s3,
     hold: hold,
     scratch: [here, there]}
  end

  defp restore({app, key, nil}), do: Application.delete_env(app, key)
  defp restore({app, key, value}), do: Application.put_env(app, key, value)

  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  defp custody(w, port, args), do: call(port, w.token, w.network, "custody", args)

  # a file of `size` bytes with a text in it that the bucket must not show
  defp content(size),
    do:
      "the secret clause of the contract. "
      |> :binary.copy(div(size, 35) + 1)
      |> binary_part(0, size - 16)
      |> Kernel.<>(:crypto.strong_rand_bytes(16))

  defp announce(w, data) do
    assert %{error?: false, body: link} =
             custody(w, w.one, %{
               "action" => "deposit",
               "requestId" => unique("req"),
               "area" => "projects",
               "name" => "big.bin",
               "size" => byte_size(data),
               "sha256" => sha(data)
             })

    link
  end

  defp http(port, method, url, body \\ nil) do
    url = String.replace(url, ~r{^https?://[^/]+}, "http://127.0.0.1:#{port}")
    url = String.to_charlist(url)

    request =
      case {method, body} do
        {:get, nil} -> {url, []}
        {_, nil} -> {url, [], ~c"application/octet-stream", ""}
        {_, body} -> {url, [], ~c"application/octet-stream", body}
      end

    {:ok, {{_, status, _}, _, response}} =
      :httpc.request(method, request, [timeout: 120_000], body_format: :binary)

    {status, response}
  end

  defp put_part(port, link, data, n) do
    part = binary_part(data, (n - 1) * @part, min(@part, byte_size(data) - (n - 1) * @part))
    url = String.replace(link["partUrl"], "{part}", Integer.to_string(n))
    assert {200, _} = http(port, :put, url, part)
  end

  defp complete(port, link), do: http(port, :post, link["completeUrl"])

  defp documents(w), do: custody(w, w.one, %{"action" => "list"}).body["documents"]

  defp download(w, port, id) do
    assert %{body: %{"downloadUrl" => url}} =
             custody(w, w.one, %{"action" => "get", "documentId" => id})

    assert {200, bytes} = http(port, :get, url)
    bytes
  end

  defp objects(w) do
    {:ok, keys} =
      S3.list(w.s3, Path.join([w.s3.prefix, w.network, ""]) |> String.trim_leading("/"))

    keys
  end

  # sends the parts of a file, each to the server given
  defp send_parts(w, link, data, ports) do
    for {port, n} <- Enum.with_index(ports, 1), do: put_part(port, link, data, n)
    assert link["parts"] == length(ports)
    w
  end

  def round_trip(w) do
    data = content(2_500_000)
    link = announce(w, data)
    send_parts(w, link, data, [w.one, w.two, w.one])
    # a part sent again, to the other server
    put_part(w.two, link, data, 1)

    parts = objects(w)
    assert length(parts) == 4

    for key <- parts do
      {:ok, _, _, raw} = S3.get(w.s3, key)
      assert :binary.match(raw, "secret clause") == :nomatch
    end

    for dir <- w.scratch, do: assert(File.ls!(dir) == [])

    assert {201, body} = complete(w.two, link)
    assert %{"documentId" => id, "sha256" => hash} = JSON.decode!(body)
    assert hash == sha(data)

    for port <- [w.one, w.two], do: assert(sha(download(w, port, id)) == sha(data))
    assert {200, again} = complete(w.one, link)
    assert JSON.decode!(again)["documentId"] == id
  end

  # the other server starts to complete and stops at its first read of the bucket
  defp held_completion(w, link) do
    File.write!(Path.join(w.hold, "hold"), "")
    task = Task.async(fn -> complete(w.two, link) end)
    Instance.wait_for(Path.join(w.hold, "holding"))
    task
  end

  defp release(w), do: File.write!(Path.join(w.hold, "release"), "")

  defp staged(w) do
    data = content(2_000_000)
    link = announce(w, data)
    send_parts(w, link, data, [w.one, w.two])
    {data, link}
  end

  def retired(w) do
    assert %{error?: false, body: %{"documentId" => id}} =
             custody(w, w.one, %{
               "action" => "deposit",
               "requestId" => unique("req"),
               "area" => "projects",
               "title" => "Plan",
               "text" => "version one"
             })

    data = content(2_000_000)

    assert %{error?: false, body: link} =
             custody(w, w.one, %{
               "action" => "deposit",
               "requestId" => unique("req"),
               "documentId" => id,
               "name" => "two.bin",
               "size" => byte_size(data),
               "sha256" => sha(data)
             })

    put_part(w.two, link, data, 1)
    :ok = S3Vault.remove_pending()
    assert length(objects(w)) == 2

    assert %{error?: false} =
             custody(w, w.one, %{
               "action" => "retire",
               "documentId" => id,
               "requestId" => unique("req")
             })

    :ok = S3Vault.remove_pending()
    assert objects(w) == []
    # nothing is left to complete
    assert {status, _} = complete(w.two, link)
    assert status >= 400
    assert documents(w) |> Enum.all?(&(&1["documentId"] == id))
  end

  @doc "`fail.(fun)` makes the store fail the requests `fun` names."
  def failing(w, fail) do
    data = content(1_500_000)
    link = announce(w, data)
    put_part(w.one, link, data, 1)
    url = String.replace(link["partUrl"], "{part}", "2")
    second = binary_part(data, @part, byte_size(data) - @part)

    fail.(fn method, _ -> if method == "PUT", do: 500 end)
    assert {503, body} = http(w.two, :put, url, second)
    assert JSON.decode!(body)["error"]["code"] == "vault_unavailable"

    fail.(fn _, _ -> nil end)
    put_part(w.two, link, data, 2)

    # first what is read of the parts, then what is written of the file
    Enum.each(["GET", "PUT"], &refused_completion(w, link, fail, &1))

    fail.(fn _, _ -> nil end)
    assert {201, body} = complete(w.one, link)
    assert JSON.decode!(body)["sha256"] == sha(data)
  end

  defp refused_completion(w, link, fail, failed) do
    fail.(fn method, _ -> if method == failed, do: 500 end)
    assert {503, body} = complete(w.one, link)
    assert JSON.decode!(body)["error"]["code"] == "vault_unavailable"
    assert documents(w) == []
  end

  def at_once(w) do
    {data, link} = staged(w)
    task = held_completion(w, link)

    # longer than a claim lasts without being renewed
    Process.sleep(6_000)
    assert {409, body} = complete(w.one, link)
    assert %{"error" => %{"code" => "completing"}} = JSON.decode!(body)

    release(w)
    assert {201, first} = Task.await(task, 60_000)
    assert {200, again} = complete(w.one, link)
    assert JSON.decode!(again) == JSON.decode!(first)
    assert [%{"documentId" => id}] = documents(w)
    assert sha(download(w, w.one, id)) == sha(data)
  end

  def taken_over(w) do
    {data, link} = staged(w)
    task = held_completion(w, link)

    # as if the other had not been heard of for the life of its claim
    Repo.query!("DELETE FROM knowledge.upload_claims", [])
    assert {201, body} = complete(w.one, link)
    %{"documentId" => id} = JSON.decode!(body)

    release(w)
    assert {409, refused} = Task.await(task, 60_000)
    assert JSON.decode!(refused)["error"]["code"] in ["completing", "content_unavailable"]
    assert [%{"documentId" => ^id}] = documents(w)
    assert sha(download(w, w.two, id)) == sha(data)
  end

  def killed(w) do
    {data, link} = staged(w)
    File.write!(Path.join(w.hold, "hold"), "")
    # the request dies with its server, so nobody waits for its answer
    url = String.replace(link["completeUrl"], ~r{^https?://[^/]+}, "http://127.0.0.1:#{w.two}")

    {:ok, _} =
      :httpc.request(
        :post,
        {String.to_charlist(url), [], ~c"application/octet-stream", ""},
        [timeout: 60_000],
        sync: false,
        receiver: fn _ -> :ok end
      )

    Instance.wait_for(Path.join(w.hold, "holding"))
    Instance.kill(w.other)

    # the claim it left is still good
    assert {409, _} = complete(w.one, link)
    assert documents(w) == []

    assert {201, body} =
             Enum.find_value(1..200, fn _ ->
               Process.sleep(100)
               result = complete(w.one, link)
               if elem(result, 0) != 409, do: result
             end)

    %{"documentId" => id} = JSON.decode!(body)
    assert [%{"documentId" => ^id}] = documents(w)
    assert sha(download(w, w.one, id)) == sha(data)
  end
end
