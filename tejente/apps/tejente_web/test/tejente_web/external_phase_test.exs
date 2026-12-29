defmodule TejenteWeb.ExternalPhaseTest do
  # XP (SPRINT-150, ADR-143): the three addresses a system answers its phase at, over HTTP.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Cases.Application.{Get, Start}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.ExternalSystems.Application.Deliver
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Work.Application.Close
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, RecordingSender, WebHelpers}

  setup do
    RecordingSender.use_in_test()
    %{port: port} = McpHelpers.start_server()

    network =
      McpHelpers.create_network(McpHelpers.unique("red"), [
        %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
      ])

    McpHelpers.add_member(network, AuthHelpers.create_user(), "marta", ["role:partner"])
    register!(network, "extsys_a", "Builder")
    %{port: port, network: network, ip: McpHelpers.unique("ip")}
  end

  defp deps(network), do: WebHelpers.deps(network)
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp register!(network, id, name) do
    system = %ExternalSystem{
      id: id,
      name: name,
      created_by: "marta",
      created_at: DateTime.utc_now(),
      confirmed: %Endpoint{
        url: "https://#{id}.example.com/hook",
        secret: "whsec_" <> Base.encode64(String.duplicate("k", 32)),
        areas: :all
      }
    }

    store = Stores.postgres().external_systems
    scope = TejenteWeb.Composition.scheduled_deps(network).scope
    Stores.postgres().uow.in_areas(scope, [], &store.insert(&1, system))
  end

  # a case whose second phase is the system's, and the code its notice carries
  defp at_system!(network) do
    phase = &%{name: &1, responsible: &2, closes: "c", work_title: "#{&1} {case}"}
    d = deps(network)

    {:ok, created} =
      Propose.run(d, "marta", %{
        request_id: req(),
        area: "projects",
        name: "Delivery",
        phases: [
          Map.put(phase.("plan", %{person: "marta"}), :next, "build"),
          Map.put(phase.("build", %{system: "extsys_a"}), :next, "review"),
          phase.("review", %{person: "marta"})
        ]
      })

    {:ok, _} =
      Decide.run(d, "marta", %{request_id: req(), ids: [created.version_id], action: :approve})

    {:ok, started} = Start.run(d, "marta", %{request_id: req(), area: "projects", name: "Acme"})
    cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Planned."}
    {:ok, %{case: %{next_work_id: work_id}}} = Close.run(d, "marta", cmd)

    {:ok, _} = Deliver.run(TejenteWeb.Composition.scheduled_deps(network))
    assert_receive {:external_message, message}
    %{"actions" => actions} = JSON.decode!(message.body)
    %{case_id: started.case_id, work_id: work_id, actions: actions, code: actions["code"]}
  end

  defp put(ctx, action, code, body, opts \\ []) do
    headers =
      [{~c"x-forwarded-for", String.to_charlist(opts[:ip] || ctx.ip)}] ++
        if(code, do: [{~c"authorization", String.to_charlist("Bearer " <> code)}], else: [])

    url = String.to_charlist("http://127.0.0.1:#{ctx.port}/external/phase/#{action}")
    body = if is_binary(body), do: body, else: JSON.encode!(body)

    {:ok, {{_, status, _}, sent, answer}} =
      :httpc.request(
        :put,
        {url, headers, ~c"application/json", body},
        [],
        body_format: :binary
      )

    headers = Map.new(sent, fn {k, v} -> {to_string(k), to_string(v)} end)
    {status, JSON.decode!(answer), headers}
  end

  test "XP5 XP6 a case goes from start to end with only the answers of the system", ctx do
    %{code: code, case_id: case_id, actions: actions} = at_system!(ctx.network)

    for name <- ~w(note close block),
        do: assert(URI.parse(actions[name]["url"]).path == "/external/phase/#{name}")

    assert {200, %{"work" => "in_progress", "case" => "open"} = answer, _} =
             put(ctx, "note", code, %{id: "1", text: "Started."})

    assert map_size(answer) == 2

    assert {200, %{"work" => "done", "case" => "open"}, _} =
             put(ctx, "close", code, %{reason: "Built.", note: "All green."})

    assert {200, %{"work" => "done", "case" => "open"}, _} =
             put(ctx, "close", code, %{reason: "Built."})

    {:ok, found} = Get.run(deps(ctx.network), "marta", %{id: case_id})
    assert found.phase == "review"
    assert [_, %{closed_by: "extsys_a"}, %{assignees: ["marta"]}] = found.steps
  end

  test "XP2 the pages name the system that answered, not its id", %{conn: conn} = ctx do
    {conn, user} = AuthHelpers.log_in(conn)
    McpHelpers.add_member(ctx.network, user, "leo", ["role:partner"])
    %{code: code, case_id: case_id, work_id: work_id} = at_system!(ctx.network)
    assert {200, _, _} = put(ctx, "note", code, %{text: "Started."})
    assert {200, _, _} = put(ctx, "close", code, %{reason: "Built."})

    {:ok, found} = Get.run(deps(ctx.network), "marta", %{id: case_id})
    next = List.last(found.steps).work_id

    for path <- ["work/#{work_id}", "work/#{next}", "cases/#{case_id}"] do
      {:ok, _, html} = live(conn, "/n/#{ctx.network}/#{path}")
      assert html =~ "Builder", path
      refute html =~ "extsys_a", path
    end
  end

  test "XP9 every wrong code gets the same 401, whatever it sends", ctx do
    %{code: code} = at_system!(ctx.network)
    [_, delivery, mac] = String.split(code, ".")
    nowhere = Base.url_encode64("nowhere", padding: false)

    answers =
      for {bad, body} <- [
            {nil, %{reason: "r"}},
            {"x", %{reason: "r"}},
            {code <> "x", %{reason: "r"}},
            {Enum.join([nowhere, delivery, mac], "."), %{reason: "r"}},
            {code <> "x", "not json"},
            {code <> "x", String.duplicate("a", 70_000)},
            {code <> "x", %{}}
          ],
          action <- ~w(note close block) do
        # an address apart for each: 20 wrong codes in a minute are answered 429
        {status, answer, headers} = put(ctx, action, bad, body, ip: McpHelpers.unique("ip"))
        {status, answer, headers["content-type"]}
      end

    assert [{401, %{"error" => "invalid_code"}, _}] = Enum.uniq(answers)
  end

  test "XP16 reads JSON of 64 KB at most", ctx do
    %{code: code} = at_system!(ctx.network)
    assert {400, %{"error" => "invalid_json"}, _} = put(ctx, "note", code, "not json")
    assert {400, %{"error" => "invalid_json"}, _} = put(ctx, "note", code, "[1]")

    assert {413, %{"error" => "too_large"}, _} =
             put(ctx, "note", code, %{text: String.duplicate("a", 66_000)})
  end

  test "XP16 says what is wrong of an answer without telling of the case", ctx do
    %{code: code} = at_system!(ctx.network)

    assert {422, %{"error" => "reason_required", "message" => message}, _} =
             put(ctx, "close", code, %{})

    refute message =~ "build"

    assert {422, %{"error" => "invalid_input"}, _} =
             put(ctx, "note", code, %{text: String.duplicate("a", 2001)})
  end

  test "XP16 a refusal names nothing of the case, whatever the use case said", ctx do
    %{code: code} = at_system!(ctx.network)

    assert {422, %{"error" => "invalid_input", "message" => message}, _} =
             put(ctx, "close", code, %{reason: "r", branch: "yes"})

    refute message =~ "build"
  end

  test "XP16 has its own words for every refusal, and one for anything else" do
    said =
      for code <- ~w(invalid_code work_ended note_id_used invalid_input forbidden_data notes_limit
                     reason_required branch_required approval_required work_waiting
                     invalid_transition network_suspended area_retiring)a,
          into: %{},
          do: {code, TejenteWeb.ExternalPhasePlug.refusal(code)}

    generic = TejenteWeb.ExternalPhasePlug.refusal(:something_new)
    assert {409, "refused", "This cannot be done."} = generic
    refute generic in Map.values(said)

    for code <- [:not_found, :area_not_found, :conflict, :unknown_recipient],
        do: assert(TejenteWeb.ExternalPhasePlug.refusal(code) == generic)

    for {_, {status, error, message}} <- said do
      assert status in [401, 409, 422]
      assert error =~ ~r/^[a-z_]+$/
      refute message =~ "#{"#"}{"
    end
  end

  test "XP9 a code written another way is not the code", ctx do
    %{code: code} = at_system!(ctx.network)
    {head, last} = String.split_at(code, -1)
    alphabet = ~c"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    [_, _, mac] = String.split(code, ".")

    # the last character of 32 bytes in base64 has two bits that say nothing
    twin =
      Enum.find_value(alphabet, fn c ->
        other = binary_part(mac, 0, byte_size(mac) - 1) <> <<c>>

        if <<c>> != last and
             Base.url_decode64(other, padding: false) == Base.url_decode64(mac, padding: false),
           do: head <> <<c>>
      end)

    assert twin
    assert {401, _, _} = put(ctx, "note", twin, %{text: "t"})
  end

  test "XP16 counts a code by its delivery, and keeps no address as it came", ctx do
    %{code: code, actions: actions} = at_system!(ctx.network)
    [_, delivery, _] = String.split(code, ".")
    address = "203.0.113.7-" <> String.duplicate("x", 500)

    {200, _, _} = put(ctx, "note", code, %{text: "t"})
    {401, _, _} = put(ctx, "note", "bad", %{}, ip: address)

    kept = :sys.get_state(TejenteWeb.RateWindow)
    assert Map.has_key?(kept, {:external_code, ctx.network, delivery, 0})
    assert actions["work_id"]
    refute inspect(Map.keys(kept), limit: :infinity, printable_limit: :infinity) =~ "203.0.113.7"
  end

  test "XP16 wrong codes sent at once are counted one by one", ctx do
    # well formed and of this network: each is checked against what is stored, so they overlap
    encode = &Base.url_encode64(&1, padding: false)
    bad = "#{encode.(ctx.network)}.msg_none.#{encode.(:binary.copy("a", 32))}"

    answers =
      1..60
      |> Task.async_stream(
        fn _ ->
          Plug.Test.conn(:put, "/external/phase/note", "{}")
          |> Plug.Conn.put_req_header("authorization", "Bearer " <> bad)
          |> Plug.Conn.put_req_header("x-forwarded-for", ctx.ip)
          |> TejenteWeb.ExternalPhasePlug.call([])
          |> Map.fetch!(:status)
        end,
        max_concurrency: 60
      )
      |> Enum.map(fn {:ok, status} -> status end)

    assert Enum.count(answers, &(&1 == 401)) == 20
    assert Enum.count(answers, &(&1 == 429)) == 40
  end

  test "XP16 takes 60 requests of a code in a minute", ctx do
    %{code: code} = at_system!(ctx.network)

    for _ <- 1..60, do: assert({422, _, _} = put(ctx, "note", code, %{}))

    assert {429, %{"error" => "too_many_requests"}, headers} =
             put(ctx, "note", code, %{}, ip: "another-" <> ctx.ip)

    assert headers["retry-after"] == "60"
  end

  test "XP16 an address that sends wrong codes is stopped, others are not", ctx do
    %{code: code} = at_system!(ctx.network)
    for n <- 1..20, do: assert({401, _, _} = put(ctx, "note", "bad#{n}", %{}))
    assert {429, _, _} = put(ctx, "note", "bad", %{})
    assert {429, _, _} = put(ctx, "note", code, %{text: "t"})
    assert {200, _, _} = put(ctx, "note", code, %{text: "t"}, ip: "another-" <> ctx.ip)
  end

  test "XP13 the code is not in the log", ctx do
    %{code: code} = at_system!(ctx.network)
    [_, _, mac] = String.split(code, ".")

    log =
      ExUnit.CaptureLog.capture_log([level: :debug], fn ->
        level = Logger.level()
        Logger.configure(level: :debug)
        put(ctx, "note", code, %{text: "t"})
        put(ctx, "close", code <> "x", %{reason: "r"})
        put(ctx, "close", code, %{reason: "r"})
        Logger.configure(level: level)
      end)

    assert log =~ "/external/phase/close"
    refute log =~ mac
  end
end
