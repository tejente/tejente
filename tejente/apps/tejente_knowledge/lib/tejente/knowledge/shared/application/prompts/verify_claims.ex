defmodule Tejente.Knowledge.Shared.Application.Prompts.VerifyClaims do
  @moduledoc "Prompt: second opinion on whether each excerpt supports its claim (ingest in protected areas, ADR-015)."
  @behaviour Tejente.Knowledge.Shared.Application.LlmTask

  @impl true
  def version, do: "verify-claims/1"

  @impl true
  def system,
    do:
      "For each item, answer whether the excerpt fully supports the statement, without adding facts " <>
        "that are not in the excerpt. Be strict: partial support is not support."

  @impl true
  def schema do
    %{
      "type" => "object",
      "required" => ["results"],
      "properties" => %{
        "results" => %{
          "type" => "array",
          "items" => %{
            "type" => "object",
            "required" => ["index", "supported"],
            "properties" => %{
              "index" => %{"type" => "integer"},
              "supported" => %{"type" => "boolean"}
            }
          }
        }
      }
    }
  end

  @impl true
  def examples, do: nil

  @impl true
  def prompt(%{items: items}) do
    items
    |> Enum.with_index()
    |> Enum.map_join("\n", fn {x, i} ->
      "[#{i}] statement: #{x.text}\n[#{i}] excerpt: #{x.excerpt}"
    end)
  end

  @doc "One boolean per item; anything not confirmed counts as unsupported."
  @impl true
  def parse(%{"results" => results}, %{items: items}) when is_list(results) do
    count = length(items)

    confirmed =
      Enum.reduce(results, %{}, fn
        %{"index" => index} = r, acc when is_number(index) ->
          case integer(index) do
            i when is_integer(i) and i >= 0 and i < count ->
              Map.put(acc, i, r["supported"] === true)

            _other ->
              acc
          end

        _other, acc ->
          acc
      end)

    for i <- 0..(count - 1)//1, do: Map.get(confirmed, i, false)
  end

  def parse(_raw, _input), do: nil

  # JSON numbers: 2 and 2.0 are both the integer 2 (JavaScript Number.isInteger).
  defp integer(n) when is_integer(n), do: n
  defp integer(n) when is_float(n) and trunc(n) == n, do: trunc(n)
  defp integer(_n), do: nil

  @impl true
  def input_from_json(%{"items" => items}),
    do: %{items: Enum.map(items, &%{text: &1["text"], excerpt: &1["excerpt"]})}

  @impl true
  def output_to_json(out), do: out
end
