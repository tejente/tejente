defmodule TejenteWeb.Mcp.ActionFieldsTest do
  # A tool with several actions refuses a field the called action does not use (IE7, ADR-097): the
  # fields of an action are the ones its `help` entry lists.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.Mcp.{Definitions, Input}

  @refused "is not a field of"

  # Fields the code reads and their action did not list.
  @corrected [
    {:decide, "approve", "reason"},
    {:handoff, "inbox", "handoffId"},
    {:manage_areas, "create", "areaId"},
    {:manage_areas, "update", "id"},
    {:manage_areas, "retire", "id"},
    {:member, "remove", "reason"},
    {:skill, "get", "agent"}
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("af"))
    owner = member(network, "ana", :person, ["role:manager"])
    {:ok, call: fn name, args -> call(port, owner, network, name, args) end}
  end

  defp rid, do: "request-#{System.unique_integer([:positive])}"

  defp message(%{
         error?: true,
         body: %{"error" => %{"code" => "invalid_input", "message" => text}}
       }),
       do: text

  defp fields(tool),
    do: Definitions.input(tool).properties |> Map.keys() |> Enum.map(&to_string/1)

  # Every action of every tool with a selector, with the fields its `help` entry lists.
  defp actions do
    for {tool, %{selector: selector, actions: actions}} <- Definitions.entries(),
        selector,
        action <- actions do
      chosen = if action.name, do: %{selector => action.name}, else: %{}
      {tool, selector, chosen, action.required ++ action.optional}
    end
  end

  defp checked(tool, args) do
    case Input.check(tool, args) do
      :ok -> ""
      {:error, text} -> text
    end
  end

  test "IE7 work search refuses state and says to filter with states", %{call: call} do
    text = message(call.("work", %{"action" => "search", "state" => "blocked"}))

    assert text =~ "state is not a field of work search"
    assert text =~ "states, a list"
    assert text =~ ~s(help {"tool": "work", "action": "search"})
  end

  test "IE7 the refusal names the closest field and the actions the field belongs to", %{
    call: call
  } do
    text = message(call.("work", %{"action" => "search", "assignees" => ["ana"]}))

    assert text =~ "assignees is not a field of work search"
    assert text =~ "the closest field of search is assignee"
    assert text =~ "a field of create"
  end

  test "IE7 requestId is accepted in a read", %{call: call} do
    assert %{error?: false} = call.("work", %{"action" => "search", "requestId" => rid()})
    assert %{error?: false} = call.("entity", %{"action" => "search", "requestId" => rid()})
  end

  test "IE7 pending and list_areas refuse what their picture and their list do not use", %{
    call: call
  } do
    text = message(call.("pending", %{"action" => "diagram", "limit" => 1}))
    assert text =~ "limit is not a field of pending diagram"

    text = message(call.("list_areas", %{"language" => "es"}))
    assert text =~ "language is not a field of list_areas without action"
    assert text =~ "a field of diagram"
  end

  test "IE7 pointer update says that instructions change with revise", %{call: call} do
    text =
      message(
        call.("pointer", %{
          "action" => "update",
          "requestId" => rid(),
          "id" => "pointer_x",
          "tool" => "get_customer"
        })
      )

    assert text =~ "tool is not a field of pointer update"
    assert text =~ "revise"
  end

  test "IE7 every field of the schema an action does not list is refused" do
    for {tool, selector, chosen, listed} <- actions(),
        field <- fields(tool) -- [selector, "requestId" | listed] do
      args = Map.put(chosen, field, "x")

      assert checked(tool, args) =~ "#{field} #{@refused} #{tool}",
             "#{tool} #{inspect(args)}"
    end
  end

  test "IE7 every field an action lists, and requestId, is accepted" do
    for {tool, _selector, chosen, listed} <- actions(),
        field <- Enum.uniq(listed ++ Enum.filter(["requestId"], &(&1 in fields(tool)))),
        not is_map_key(chosen, field) do
      args = Map.put(chosen, field, "x")

      refute checked(tool, args) =~ @refused, "#{tool} #{inspect(args)}"
    end
  end

  test "IE7 the lists carry the fields the code reads" do
    for {tool, name, field} <- @corrected do
      selector = Definitions.entries()[tool].selector

      refute checked(tool, %{selector => name, field => "x"}) =~ @refused,
             "#{tool} #{name} #{field}"
    end
  end

  test "IE7 an unknown or missing action keeps its error, and a tool without selector is as before" do
    for args <- [%{"context" => "x"}, %{"mode" => "nope", "context" => "x"}] do
      refute checked(:explore, args) =~ @refused
    end

    for {tool, %{selector: nil}} <- Definitions.entries(), field <- fields(tool) do
      refute checked(tool, %{field => "x"}) =~ @refused, "#{tool} #{field}"
    end
  end
end
