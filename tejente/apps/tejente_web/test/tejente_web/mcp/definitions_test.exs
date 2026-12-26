defmodule TejenteWeb.Mcp.DefinitionsTest do
  # A tool is its definition module (schema, description and help), its place in the list and its route
  # (ADR-096). This checks that no part is missing, never what a tool says.
  use ExUnit.Case, async: true

  alias Phantom.Tool.JSONSchema
  alias TejenteWeb.Mcp.{Definitions, Router}

  # The modules of the namespace that define no tool.
  @helpers [Definitions.Entry, Definitions.Fields]

  setup_all do
    Phantom.Cache.register(Router)
    %{routes: Map.new(Phantom.Cache.list(nil, Router, :tools), &{&1.name, &1})}
  end

  test "MC25 every tool of the list has a module with schema, description and help" do
    missing =
      for {tool, definition} <- Definitions.modules(),
          part <- [:schema, :description, :help],
          not (Code.ensure_loaded?(definition) and function_exported?(definition, part, 0)),
          do: "#{tool} has no #{part}"

    assert missing == []

    for {tool, definition} <- Definitions.modules() do
      assert %{type: "object", properties: %{}} = definition.schema(), "schema of #{tool}"
      assert "" <> <<_, _::binary>> = definition.description(), "description of #{tool}"

      assert %{purpose: <<_, _::binary>>, actions: [_ | _]} = definition.help(),
             "help of #{tool}"
    end
  end

  test "MC25 every tool of the list has a route that takes what its module says", %{
    routes: routes
  } do
    for {tool, definition} <- Definitions.modules() do
      route = routes[to_string(tool)]
      assert route, "#{tool} has no route in Router"

      assert route.description == definition.description(),
             "the route of #{tool} does not take its description from #{inspect(definition)}"

      assert JSONSchema.to_json(route.input_schema) ==
               JSONSchema.to_json(JSONSchema.build(definition.schema())),
             "the route of #{tool} does not take its schema from #{inspect(definition)}"
    end
  end

  test "MC25 every route and every definition module is a tool of the list", %{routes: routes} do
    listed = Definitions.modules()

    assert Map.keys(routes) -- Enum.map(Map.keys(listed), &to_string/1) == [],
           "routes without a definition module"

    {:ok, compiled} = :application.get_key(:tejente_web, :modules)

    defined =
      Enum.filter(compiled, &String.starts_with?(Atom.to_string(&1), "#{Definitions}."))

    assert (defined -- @helpers) -- Map.values(listed) == [],
           "definition modules that are not in Definitions.modules/0"

    for {tool, definition} <- listed do
      assert definition == Module.concat(Definitions, Macro.camelize(to_string(tool))),
             "#{tool} is listed with the module of another tool"
    end
  end
end
