defmodule TejenteWeb.Mcp.HelpTest do
  # What a client needs to call a tool right the first time: a schema it can render (ADR-049) and the
  # `help` tool (ADR-053), over HTTP.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Phantom.Tool.JSONSchema
  alias Tejente.Knowledge.Follows.Domain.{Events, Template}
  alias Tejente.Knowledge.History.Application.ListEvents
  alias TejenteWeb.Mcp.{Definitions, Help, Input}

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("h"))
    owner = member(network, "ana", :person, ["role:manager"])
    call = fn name, args -> call(port, owner, network, name, args) end
    list = fn -> rpc(port, owner, network, "tools/list").message["result"]["tools"] end
    {:ok, call: call, list: list, network: network, owner: owner}
  end

  defp published(list, name), do: Enum.find(list.(), &(&1["name"] == name))

  defp hidden_keywords(%{} = node) do
    wrapped =
      for %{} = branch <- List.wrap(node["anyOf"]),
          Map.has_key?(branch, "required") or Map.has_key?(branch, "enum"),
          do: branch

    wrapped ++ Enum.flat_map(Map.values(node), &hidden_keywords/1)
  end

  defp hidden_keywords(list) when is_list(list), do: Enum.flat_map(list, &hidden_keywords/1)
  defp hidden_keywords(_value), do: []

  test "MC11 the listed schemas carry a plain required and enum", %{list: list} do
    for tool <- list.() do
      assert hidden_keywords(tool["inputSchema"]) == [], tool["name"]
    end

    explore = published(list, "explore")["inputSchema"]
    assert explore["required"] == ["mode"]
    assert "to_review" in explore["properties"]["mode"]["enum"]

    assert published(list, "work")["inputSchema"]["properties"]["claim"]["required"] == [
             "text",
             "source"
           ]
  end

  test "MC24 every field of a schema appears in an action of its help entry" do
    for tool <- Definitions.tools(), tool != :whoami do
      listed =
        for action <- Help.entry(tool).actions,
            field <- action.required ++ action.optional,
            into: MapSet.new(),
            do: field

      for field <- Map.keys(Definitions.input(tool).properties) do
        assert to_string(field) in listed, "help of #{tool} never mentions #{field}"
      end
    end
  end

  test "MC24 help of decide lists channel, level, audience and deadline as optional fields of approve" do
    approve = Enum.find(Help.entry(:decide).actions, &(&1.name == "approve"))
    for field <- ~w(channel level audience deadline), do: assert(field in approve.optional)
  end

  test "MC12 the descriptions name the fields a call needs", %{list: list} do
    for {tool, fields} <- [
          {"explore", ["mode"]},
          {"custody", ["action", "requestId", "area", "base64"]},
          {"handoff", ["action", "requestId", "text"]},
          {"work", ["action", "requestId"]}
        ],
        field <- fields do
      assert published(list, tool)["description"] =~ field, "#{tool} does not say #{field}"
    end
  end

  test "CU10 the custody description and help say when to use the upload link", %{
    call: call,
    list: list
  } do
    description = published(list, "custody")["description"]
    assert description =~ "anything that is not small text"
    assert description =~ "uploadUrl"

    assert %{error?: false, body: body} = call.("help", %{"tool" => "custody"})
    assert JSON.encode!(body) =~ "anything that is not small text"
  end

  test "CU18 the custody description and help say how a file above the part size is sent in parts",
       %{
         call: call,
         list: list
       } do
    description = published(list, "custody")["description"]
    assert description =~ "partUrl"
    assert description =~ "completeUrl"
    assert description =~ "split"

    assert %{error?: false, body: body} = call.("help", %{"tool" => "custody"})
    help = JSON.encode!(body)
    assert help =~ "partUrl" and help =~ "completeUrl" and help =~ "split -b"
    assert help =~ "1 to parts" or help =~ "from 1"
  end

  test "MC12 a deposit without area says to send it", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"code" => "invalid_input", "message" => text}}} =
             call.("custody", %{
               "action" => "deposit",
               "requestId" => "request-no-area",
               "name" => "a.md",
               "text" => "x"
             })

    assert text =~ "deposit needs area"
    assert text =~ "list_areas"
  end

  test "MC13 help lists the tools the key can use", %{call: call, list: list} do
    assert %{error?: false, body: %{"tools" => tools, "conventions" => [_ | _]}} =
             call.("help", %{})

    assert Enum.sort(Enum.map(tools, & &1["tool"])) == Enum.sort(Enum.map(list.(), & &1["name"]))
  end

  test "MC13 help explains a tool and one of its actions", %{call: call} do
    assert %{error?: false, body: %{"actions" => actions, "fields" => fields}} =
             call.("help", %{"tool" => "custody"})

    assert Enum.map(actions, & &1["name"]) == ~w(deposit list get share retire)
    assert Map.has_key?(fields, "requestId")

    assert %{error?: false, body: %{"actions" => [%{"name" => "deposit", "example" => example}]}} =
             call.("help", %{"tool" => "custody", "action" => "deposit"})

    assert example["action"] == "deposit"
  end

  test "MC13 an unknown tool or action answers with the valid names", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"message" => tool}}} =
             call.("help", %{"tool" => "nope"})

    assert tool =~ "custody"

    assert %{error?: true, body: %{"error" => %{"message" => action}}} =
             call.("help", %{"tool" => "work", "action" => "nope"})

    assert action =~ "create, search, get, update, close"
  end

  test "MC13 every tool has help, and every example is a valid call of it" do
    for tool <- Definitions.tools() do
      entry = Help.entry(tool)
      assert entry, "no help for #{tool}"
      properties = Map.keys(Definitions.input(tool).properties) |> Enum.map(&to_string/1)

      for action <- entry.actions, example <- action.examples do
        assert Input.check(tool, example) == :ok, "#{tool} #{inspect(example)}"
        assert JSONSchema.validate_json(Definitions.input(tool), example) == []
        assert action.required -- Map.keys(example) == [], "#{tool} #{inspect(example)}"
        assert (action.required ++ action.optional) -- properties == [], "#{tool}"
      end
    end
  end

  test "MC13 the actions of help are the values the schema allows" do
    for tool <- Definitions.tools(), entry = Help.entry(tool), entry.selector do
      properties = Definitions.input(tool).properties
      field = Map.fetch!(properties, String.to_existing_atom(entry.selector))
      [%{enum: values}] = field.anyOf
      # an action with no name is the call without it
      assert Enum.map(entry.actions, & &1.name) |> Enum.reject(&is_nil/1) == values, "#{tool}"
    end
  end

  test "MC37 help of workflow and the description of knowledge.workflow name every type of the feed",
       %{call: call, port: port, network: network, owner: owner} do
    assert %{error?: false, body: %{"rules" => rules}} = call.("help", %{"tool" => "workflow"})

    %{message: %{"result" => %{"events" => events}}} = rpc(port, owner, network, "events/list")

    %{"description" => description} =
      Enum.find(events, &(&1["name"] == "knowledge.workflow"))

    assert Enum.any?(rules, &(&1 =~ "knowledge.workflow" and &1 =~ "knowledge.work.read"))

    for type <- ListEvents.workflow_types() do
      assert description =~ type, "the description never names #{type}"

      assert Enum.any?(rules, &Regex.match?(~r/^#{type}: \S.{10,}/, &1)),
             "help never says what #{type} means"
    end
  end

  test "WF48 help of workflow lists every event that can be subscribed, when and with phases or not",
       %{
         call: call
       } do
    help = call.("help", %{"tool" => "workflow"}).body
    text = JSON.encode!(help)

    for %{name: name, phases?: phases?} <- Events.all() do
      marker = if phases?, do: "#{name} (takes phases", else: "#{name} (no phases"
      assert text =~ marker, name
    end

    # one line per event, none of them left without its text
    lines = Enum.filter(help["rules"], &(&1 =~ ~r/^[a-z]+\.[a-z_]+ \((takes|no) phases/))
    assert length(lines) == length(Events.names())
    for line <- lines, do: assert(line =~ ~r/\): .{15,}/, line)

    for action <- ~w(subscribe subscriptions subscription unsubscribe) do
      body = call.("help", %{"tool" => "workflow", "action" => action}).body
      assert [%{"name" => ^action, "example" => %{}}] = body["actions"]
    end

    assert text =~ "subscribe tool"
    assert text =~ "knowledge.workflow"
    assert Definitions.Workflow.description() =~ "names of the events are in help"
  end

  test "WF54 help of workflow lists for each event exactly the fields the code accepts, each with its text",
       %{call: call} do
    rules = call.("help", %{"tool" => "workflow"}).body["rules"]

    for %{name: name, fields: fields} <- Events.all() do
      assert [line] = Enum.filter(rules, &String.starts_with?(&1, name <> " (")), name
      assert [_, listed] = String.split(line, "Fields: "), name

      assert Regex.scan(~r/\{\{([^}]*)\}\}/, listed) |> Enum.map(&Enum.at(&1, 1)) == fields,
             name
    end

    for field <- Template.fields() do
      assert Enum.any?(rules, &Regex.match?(~r/^\{\{#{Regex.escape(field)}\}\}: .{5,}/, &1)),
             "help never says what #{field} is"
    end

    assert Enum.any?(rules, &(&1 =~ "stop" and &1 =~ "link" and &1 =~ "unsubscribe"))
  end

  test "WF54 the examples of subscribe in help are calls that work, with a title, a body and a phase filter",
       %{call: call} do
    %{"actions" => [%{"example" => example}]} =
      call.("help", %{"tool" => "workflow", "action" => "subscribe"}).body

    events = example["events"]
    assert Enum.any?(events, &(&1["title"] =~ "{{"))
    assert Enum.any?(events, &(&1["body"] =~ "{{"))
    assert Enum.any?(events, &is_list(&1["phases"]))
    assert :ok = Input.check(:workflow, example)

    for %{"event" => name} = entry <- events do
      %{fields: fields} = Events.fetch(name)

      for key <- ~w(title body), text = entry[key] do
        assert Template.unknown(text, fields) == [], "#{name} #{key}"
      end
    end
  end

  test "WF48 the help of subscribe points to workflow", %{call: call} do
    help = call.("help", %{"tool" => "subscribe"}).body
    assert "workflow" in help["seeAlso"]
    assert JSON.encode!(help) =~ "workflow subscribe"
  end

  test "MC14 an invalid call answers with an example that works", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"message" => text}}} =
             call.("handoff", %{"action" => "send", "message" => "hi"})

    assert text =~ ~s(help {"tool": "handoff", "action": "send"})
    assert [_, json] = Regex.run(~r/Example: (\{.*\})\. See help/, text)
    assert :ok = Input.check(:handoff, JSON.decode!(json))
  end
end
