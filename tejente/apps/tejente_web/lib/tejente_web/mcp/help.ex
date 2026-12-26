defmodule TejenteWeb.Mcp.Help do
  @moduledoc """
  The `help` tool (ADR-053): what a schema cannot say about a call. Which fields each action needs,
  how they combine, a call that works and the usual mistakes. Field names, types and limits come from
  the schemas of `Definitions`, so they cannot drift; a test checks every example against the schema of its tool.
  """
  alias TejenteWeb.Mcp.{Definitions, PublishedSchema, Router, ToolKit}

  @conventions [
    "Every write needs requestId: a new unique value (e.g. a UUID) per intended action. Send the same one to retry.",
    "Unknown arguments are rejected: there are no synonyms.",
    "A tool with several actions refuses a field the called action does not list; requestId is always accepted.",
    "Dates are ISO 8601 date-times, e.g. 2026-12-31T23:59:59Z.",
    "Ids come from other calls (search, list_claims, list_areas, member list): never invent them.",
    "Never send passwords, keys or tokens."
  ]

  def call(args, session) do
    case TejenteWeb.Mcp.Input.check(:help, args) do
      :ok -> answer(args, visible(session), session)
      {:error, message} -> ToolKit.failed(session, "invalid_input", message)
    end
  end

  @doc "The help of `tool` (its name or atom), or nil."
  def entry(tool) when is_atom(tool), do: Definitions.entries()[tool]

  def entry(name) when is_binary(name) do
    Enum.find_value(Definitions.entries(), fn {tool, entry} ->
      to_string(tool) == name && entry
    end)
  end

  def entry(_other), do: nil

  @doc "`message` followed by a call that works, for the tool this request was about."
  def teach(%{request: %{params: %{"name" => name} = params}}, message) do
    with %{} = entry <- entry(name),
         action <- chosen(entry, params["arguments"]),
         [example | _] <- action.examples do
      hint = if action.name, do: ~s(, "#{entry.selector}": "#{action.name}"), else: ""

      message <>
        " Example: " <>
        JSON.encode!(example) <> ~s(. See help {"tool": "#{name}"#{hint}}.)
    else
      _ -> message
    end
  end

  def teach(_session, message), do: message

  defp chosen(%{selector: nil, actions: [only]}, _args), do: only

  defp chosen(%{selector: selector, actions: [first | _] = actions}, args) do
    wanted = is_map(args) && args[selector]
    Enum.find(actions, first, &(&1.name == wanted))
  end

  # A key only reads about the tools it can see.
  defp visible(session),
    do: session |> Phantom.Cache.list(Router, :tools) |> Enum.map(& &1.name) |> Enum.sort()

  defp answer(%{"tool" => name} = args, visible, session) do
    if name in visible,
      do: explain(name, entry(name), args["action"], session),
      else: invalid(session, "There is no tool #{name}. Tools: #{Enum.join(visible, ", ")}.")
  end

  defp answer(_args, visible, session) do
    tools = for name <- visible, do: %{"tool" => name, "purpose" => entry(name).purpose}
    reply(session, %{"tools" => tools, "conventions" => @conventions})
  end

  defp explain(name, entry, nil, session),
    do: reply(session, describe(name, entry, entry.actions))

  defp explain(name, entry, wanted, session) do
    case Enum.filter(entry.actions, &(&1.name == wanted)) do
      [] ->
        names = entry.actions |> Enum.map(& &1.name) |> Enum.reject(&is_nil/1)

        invalid(
          session,
          "#{name} has no action #{wanted}. " <>
            if(names == [], do: "It has none.", else: "Actions: #{Enum.join(names, ", ")}.")
        )

      actions ->
        reply(session, describe(name, entry, actions))
    end
  end

  defp describe(name, entry, actions) do
    %{
      "tool" => name,
      "purpose" => entry.purpose,
      "selector" => entry.selector,
      "actions" => Enum.map(actions, &action/1),
      "fields" => fields(name),
      "rules" => entry.rules,
      "commonErrors" =>
        Enum.map(entry.errors, fn {mistake, fix} -> %{"mistake" => mistake, "fix" => fix} end),
      "seeAlso" => entry.see_also
    }
  end

  defp action(action) do
    %{
      "name" => action.name,
      "does" => action.does,
      "required" => action.required,
      "optional" => action.optional,
      "example" => List.first(action.examples),
      "otherExamples" => Enum.drop(action.examples, 1)
    }
  end

  defp fields(name) do
    tool = Enum.find(Definitions.tools(), &(to_string(&1) == name))
    PublishedSchema.tool(%{inputSchema: Definitions.input(tool)}).inputSchema.properties
  end

  defp reply(session, result), do: {:reply, Phantom.Tool.structured(result), session}

  # Not `ToolKit.failed/3`: an example of `help` would not help here.
  defp invalid(session, message) do
    error = %{error: %{code: "invalid_input", message: message}}
    {:reply, Phantom.Tool.error(JSON.encode!(error)), session}
  end
end
