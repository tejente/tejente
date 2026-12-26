defmodule TejenteWeb.Mcp.Definitions.Entry do
  @moduledoc """
  The shape of a `help` entry (ADR-053): what no schema says about a tool, and the placeholders its
  examples use.
  """

  @doc "The request id of an example."
  def rid, do: "<new-uuid>"

  @doc "The claim id of an example."
  def claim, do: "claim_<id>"

  @doc "A tool that does one thing; its optional fields are the rest of its `schema`."
  def one(schema, purpose, required, examples, extra \\ []) do
    properties = schema.properties |> Map.keys() |> Enum.map(&to_string/1)

    action = %{
      name: nil,
      does: purpose,
      required: required,
      optional: Enum.sort(properties -- required),
      examples: examples
    }

    entry(purpose, nil, [action], extra)
  end

  @doc "A tool that dispatches on `selector`. An action with no name is the call without it."
  def many(purpose, selector, actions, extra),
    do: entry(purpose, selector, actions, extra)

  @doc "One action of a tool that dispatches."
  def act(name, does, required, optional, example) do
    %{name: name, does: does, required: required, optional: optional, examples: [example]}
  end

  defp entry(purpose, selector, actions, extra) do
    %{
      purpose: purpose,
      selector: selector,
      actions: actions,
      rules: Keyword.get(extra, :rules, []),
      errors: Keyword.get(extra, :errors, []),
      see_also: Keyword.get(extra, :see_also, [])
    }
  end
end
