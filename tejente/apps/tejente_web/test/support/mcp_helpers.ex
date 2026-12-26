defmodule TejenteWeb.Test.McpHelpers do
  @moduledoc "Networks, members and JSON-RPC calls to `/n/:network/mcp` (MCP 2026-07-28 unless said otherwise)."
  import Plug.Conn

  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Shared.Actor

  @areas [
    %{
      "id" => "regulations",
      "owner" => "role:technical-architect",
      "policy" => %{"level" => "protected", "ttl" => "P6M"}
    },
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
  ]

  def areas, do: @areas

  @doc """
  Creates network `id` (instance admin) with the reference areas, its onboarding ended (ON19) so that its
  admins reach its screens; with `onboarding: :pending`, as a new one is.
  """
  def create_network(id, areas \\ @areas, opts \\ []) do
    {:ok, _} =
      CreateNetwork.run(%{actor: Actor.system(), id: id, name: id, settings: %{areas: areas}})

    unless opts[:onboarding] == :pending, do: end_onboarding(id)
    id
  end

  # no member yet who could end it, so straight to the store
  defp end_onboarding(id) do
    alias Tejente.Networks.Networks.Domain.NetworkId
    alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository

    :ok = EctoNetworkRepository.end_onboarding(NetworkId.new!(id), DateTime.utc_now())
  end

  @doc "Puts `roles` (ids) in the catalog of `network`: a role is given only if the catalog has it (RO3)."
  def seed_roles(network, roles) do
    alias Tejente.Networks.Roles.Domain.Role
    alias Tejente.Networks.Roles.Infrastructure.Persistence.EctoRoleRepository, as: Roles

    for id <- roles, Roles.get(network, id) == nil do
      :ok = Roles.save(%Role{network_id: network, id: id, name: Role.name_from_id(id)})
    end

    :ok
  end

  @doc """
  Makes `user` (from `create_user/1`) a member of `network` acting as domain actor `actor_id`. The user has
  no account role (AUTH21). A test where one account both gets a role and joins needs `real_connections/0`:
  under the sandbox each repo keeps the lock of the account until the test ends, and the other one waits.
  """
  def add_member(network, user, actor_id, roles \\ [], admin \\ false) do
    seed_roles(network, roles)

    :ok =
      AddMember.run(%{
        actor: Actor.system(),
        network: network,
        user_id: user.id,
        actor_id: actor_id,
        kind: :person,
        roles: roles,
        admin: admin
      })
  end

  @doc "The user id behind `actor_id` in `network`."
  def user_id_of(network, actor_id),
    do:
      Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository.search_actor(
        network,
        actor_id
      ).user_id

  @doc """
  Serves the endpoint on a real port (Bandit): Phantom answers inside the request process, which
  `Phoenix.ConnTest` cannot host. Call from `setup_all`; returns `%{port: port, server: pid}`.
  """
  def start_server do
    {:ok, server} = Bandit.start_link(plug: TejenteWeb.Endpoint, port: 0, ip: :loopback)
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    {:ok, _} = Application.ensure_all_started(:inets)
    %{port: port, server: server}
  end

  @doc """
  Real connections for every repo (no sandbox), for tests whose requests must really overlap.
  Everything they create has a unique name; the schemas are emptied when the module starts and when it ends. Use in `setup_all`.
  """
  def real_connections do
    repos = TejenteWeb.Test.repos()
    for repo <- repos, do: Ecto.Adapters.SQL.Sandbox.mode(repo, :auto)

    # also at the start: another app's real-connection tests (the core's contract suite) leave vectors of
    # their own model behind, which the embedding-model check of these modules would find
    empty_schemas()

    ExUnit.Callbacks.on_exit(fn ->
      empty_schemas()
      for repo <- repos, do: Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
    end)

    :ok
  end

  @doc """
  Ends the webhook deliveries a test left running. Each subscription is a process that reads the
  events for as long as it lives, and with real connections it keeps one connection of the pool:
  left alone they pile up from test to test until a later one cannot check one out.
  """
  def stop_webhook_deliveries do
    for {_, pid, _, _} <- DynamicSupervisor.which_children(Phantom.Event.Supervisor),
        is_pid(pid),
        do: DynamicSupervisor.terminate_child(Phantom.Event.Supervisor, pid)

    :ok
  end

  # What a real-connection module committed must not reach the sandboxed tests that assume empty tables.
  defp empty_schemas do
    repo = Tejente.Knowledge.Shared.Infrastructure.Repo

    %{rows: rows} =
      repo.query!(
        """
        SELECT format('%I.%I', schemaname, tablename) FROM pg_tables
        WHERE (schemaname IN ('accounts', 'networks', 'knowledge') AND tablename NOT LIKE '%schema_migrations')
          -- the OAuth clients registered by a module count against the limit of the next run
          OR (schemaname = 'public' AND tablename IN ('oauth_clients', 'oauth_tokens'))
        """,
        []
      )

    repo.query!(
      "TRUNCATE #{rows |> List.flatten() |> Enum.join(", ")} RESTART IDENTITY CASCADE",
      []
    )
  end

  @doc """
  A new member of `network`: a user without account roles with an API key, acting as domain actor `actor_id`. Returns the token.
  By default the key carries every knowledge capability; pass `permissions` to restrict it and `admin` to
  make the member a network admin (ADR-035).
  """
  def member(network, actor_id, kind \\ :person, roles \\ [], permissions \\ nil, admin \\ false) do
    user = TejenteWeb.Test.AuthHelpers.create_user()
    seed_roles(network, roles)

    :ok =
      AddMember.run(%{
        actor: Actor.system(),
        network: network,
        user_id: user.id,
        actor_id: actor_id,
        kind: kind,
        roles: roles,
        admin: admin
      })

    permissions = permissions || member_permissions(admin)

    conn =
      TejenteWeb.Test.AuthHelpers.with_api_key_of(
        Plug.Test.conn(:get, "/"),
        user,
        permissions,
        network,
        if(admin, do: network)
      )

    token(conn)
  end

  @doc """
  The knowledge capabilities a key of a member can carry: those every user holds and, for an admin of the
  network, those of its admins (SS14). A member has no account role (AUTH21).
  """
  def member_permissions(admin \\ false) do
    config = Application.get_env(:tejente_accounts, Tejente.Accounts.Authorization)
    admins = if admin, do: config[:network_admin_permissions], else: []

    Enum.filter(
      Tejente.Knowledge.Shared.Application.Permissions.permissions(),
      &(&1 in config[:implicit_permissions] or &1 in admins)
    )
  end

  @doc "Serves the tools with the real encrypted vault in a temporary folder, until the module ends."
  def use_disk_vault do
    alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

    dir = Path.join(System.tmp_dir!(), "vault-#{System.unique_integer([:positive])}")
    composition = Application.get_env(:tejente_web, TejenteWeb.Composition)
    vault = Application.get_env(:tejente_knowledge, DiskVault)

    Application.put_env(:tejente_knowledge, DiskVault,
      dir: dir,
      key: :crypto.strong_rand_bytes(32)
    )

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      Keyword.put(composition || [], :vault, DiskVault)
    )

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!(dir)
      restore(:tejente_web, TejenteWeb.Composition, composition)
      restore(:tejente_knowledge, DiskVault, vault)
    end)

    dir
  end

  defp restore(app, key, nil), do: Application.delete_env(app, key)
  defp restore(app, key, value), do: Application.put_env(app, key, value)

  @doc "A unique network id with a readable prefix."
  def unique(prefix),
    do: prefix <> "-" <> Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)

  @doc "Calls tool `name`; returns `%{error?, body}` (a tool error or a protocol error counts as error)."
  def call(port, token, network, name, args) do
    %{message: message} =
      rpc(port, token, network, "tools/call", %{"name" => name, "arguments" => args}, %{
        "mcp-name" => name
      })

    outcome(message)
  end

  defp outcome(%{"error" => error}), do: %{error?: true, body: error}
  defp outcome(%{"result" => %{"isError" => true} = r}), do: %{error?: true, body: tool_body(r)}
  defp outcome(%{"result" => r}), do: %{error?: false, body: tool_body(r)}

  defp tool_body(%{"structuredContent" => body}), do: body

  defp tool_body(%{"content" => [%{"text" => text} | rest]}) do
    # a picture is compared by its digest: two answers with different drawings differ
    images = for %{"type" => "image", "data" => data} <- rest, do: :crypto.hash(:sha256, data)
    body = JSON.decode!(text)

    if images == [],
      do: body,
      else: Map.put(body, "imageSha256", Enum.map(images, &Base.encode16/1))
  rescue
    _ -> %{"message" => text}
  end

  @doc "The token of a conn made by `with_api_key_of/3`."
  def token(conn),
    do: conn |> get_req_header("authorization") |> hd() |> String.replace_prefix("Bearer ", "")

  @doc """
  Calls `method` on the MCP endpoint of `network` as `token` (`nil` = no key). Extra `headers`
  override the defaults. Returns `%{status, headers, body, message}` (`message` = the JSON-RPC
  message, from plain JSON or an SSE `message` event, or nil).
  """
  def rpc(port, token, network, method, params \\ %{}, headers \\ %{}) do
    meta = %{
      "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
      "io.modelcontextprotocol/clientCapabilities" => %{
        "extensions" => %{"io.modelcontextprotocol/events" => %{}}
      }
    }

    body =
      JSON.encode!(%{
        jsonrpc: "2.0",
        id: 1,
        method: method,
        params: Map.put(params, "_meta", meta)
      })

    base = %{
      "accept" => "application/json, text/event-stream",
      "mcp-protocol-version" => "2026-07-28",
      "mcp-method" => method
    }

    base = if token, do: Map.put(base, "authorization", "Bearer " <> token), else: base
    post_raw(port, network, body, Map.merge(base, headers))
  end

  @doc "POSTs `body` as is (legacy `initialize`, bad JSON…)."
  def post_raw(port, network, body, headers) do
    hs = for {k, v} <- headers, do: {String.to_charlist(k), String.to_charlist(v)}
    url = ~c"http://127.0.0.1:#{port}/n/#{network}/mcp"

    {:ok, {{_, status, _}, resp_headers, resp}} =
      :httpc.request(:post, {url, hs, ~c"application/json", body}, [], body_format: :binary)

    %{
      status: status,
      headers: for({k, v} <- resp_headers, do: {to_string(k), to_string(v)}),
      body: resp,
      message: decode(resp)
    }
  end

  @doc """
  GET on the endpoint (the 2026 revision has no GET stream), `nil` = no key, with extra `headers`.
  An answer that does not end (an open stream) is `{:error, :timeout}` after a few seconds.
  """
  def get_raw(port, token, network, headers \\ %{}) do
    base = %{"accept" => "text/event-stream"}
    base = if token, do: Map.put(base, "authorization", "Bearer " <> token), else: base

    hs =
      for {k, v} <- Map.merge(base, headers), do: {String.to_charlist(k), String.to_charlist(v)}

    url = ~c"http://127.0.0.1:#{port}/n/#{network}/mcp"

    case :httpc.request(:get, {url, hs}, [timeout: 5_000], body_format: :binary) do
      {:ok, {{_, status, _}, _headers, _body}} -> status
      {:error, reason} -> {:error, reason}
    end
  end

  defp decode("event:" <> _ = sse) do
    case Regex.run(~r/^data: (.*)$/m, sse, capture: :all_but_first) do
      [data] -> JSON.decode!(data)
      _ -> nil
    end
  end

  defp decode(""), do: nil

  defp decode(body) do
    JSON.decode!(body)
  rescue
    _ -> nil
  end

  @doc """
  Opens `events/stream` for `name` and returns a handle; `next_notification/2` reads what arrives
  as `{method, params}`. `close_stream/1` ends it. `extra` adds request params, such as `cursor`.
  """
  def open_stream(port, token, network, name, args, extra \\ %{}) do
    meta = %{
      "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
      "io.modelcontextprotocol/clientCapabilities" => %{
        "extensions" => %{"io.modelcontextprotocol/events" => %{}}
      }
    }

    body =
      JSON.encode!(%{
        jsonrpc: "2.0",
        id: 1,
        method: "events/stream",
        params:
          Map.merge(extra, %{
            "name" => name,
            "arguments" => args,
            "heartbeatMs" => 60_000,
            "_meta" => meta
          })
      })

    headers = [
      {"authorization", "Bearer " <> token},
      {"accept", "application/json, text/event-stream"},
      {"content-type", "application/json"},
      {"mcp-protocol-version", "2026-07-28"},
      {"mcp-method", "events/stream"},
      {"mcp-name", name}
    ]

    # Not :httpc: under load it sometimes handed nothing to the caller, not even the headers, although
    # the server had written them. A connection of its own per stream, closed by `close_stream/1`.
    {:ok, conn} = Mint.HTTP.connect(:http, "127.0.0.1", port)
    {:ok, conn, _ref} = Mint.HTTP.request(conn, "POST", "/n/#{network}/mcp", headers, body)

    %{conn: conn, buffer: ""}
  end

  @doc "The next JSON-RPC notification of the stream, or `:timeout`. Returns `{{method, params}, stream}`."
  def next_notification(%{conn: conn, buffer: buffer} = stream, timeout \\ 3_000) do
    case Regex.run(~r/data: (\{.*\})\n/, buffer, return: :index) do
      [_, {start, len}] ->
        message = buffer |> binary_part(start, len) |> JSON.decode!()
        rest = binary_part(buffer, start + len, byte_size(buffer) - start - len)
        {{message["method"], message["params"]}, %{stream | buffer: rest}}

      nil ->
        socket = Mint.HTTP.get_socket(conn)

        receive do
          {tag, ^socket, _} = message when tag in [:tcp, :tcp_error] ->
            read_stream(stream, message, timeout)

          {:tcp_closed, ^socket} = message ->
            read_stream(stream, message, timeout)
        after
          timeout -> {:timeout, stream}
        end
    end
  end

  defp read_stream(%{conn: conn, buffer: buffer} = stream, message, timeout) do
    case Mint.HTTP.stream(conn, message) do
      {:ok, conn, responses} ->
        data = for {:data, _ref, data} <- responses, into: "", do: data
        stream = %{stream | conn: conn, buffer: buffer <> data}

        if Mint.HTTP.open?(conn),
          do: next_notification(stream, timeout),
          else: {{:closed, :by_server}, stream}

      {:error, conn, reason, _responses} ->
        {{:closed, reason}, %{stream | conn: conn}}
    end
  end

  def close_stream(%{conn: conn}), do: Mint.HTTP.close(conn)

  @doc "A local webhook receiver that echoes verification challenges and forwards every POST to `test`."
  def start_receiver(test) do
    {:ok, server} =
      Bandit.start_link(
        plug: {TejenteWeb.Test.Receiver, test: test},
        port: 0,
        ip: :loopback
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    "http://127.0.0.1:#{port}/hook"
  end

  @doc "Whether `signature` (the `webhook-signature` header) signs `body` for `secret` (Standard Webhooks)."
  def signed?(secret, id, timestamp, body, signature) do
    "whsec_" <> encoded = secret

    expected =
      :crypto.mac(:hmac, :sha256, Base.decode64!(encoded), "#{id}.#{timestamp}.#{body}")
      |> Base.encode64()

    signature |> String.split(" ") |> Enum.any?(&(&1 == "v1," <> expected))
  end
end

defmodule TejenteWeb.Test.Receiver do
  @moduledoc false
  @behaviour Plug
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, opts) do
    {:ok, body, conn} = read_body(conn)
    send(opts[:test], {:post, body, Map.new(conn.req_headers)})

    case JSON.decode!(body) do
      %{"type" => "verification", "challenge" => c} ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(200, JSON.encode!(%{challenge: c}))

      _ ->
        send_resp(conn, 200, "")
    end
  end
end
