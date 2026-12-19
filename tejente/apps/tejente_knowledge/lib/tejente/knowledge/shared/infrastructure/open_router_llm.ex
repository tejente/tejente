defmodule Tejente.Knowledge.Shared.Infrastructure.OpenRouterLlm do
  @moduledoc """
  Structured generation through OpenRouter (AD5, ADR-013). The schema goes both as
  `response_format` and in the instructions, because providers enforce it to different degrees; the
  core validates the output again. An empty answer, one that is not JSON, or one cut off at the
  token limit is an error.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.StructuredLlm

  alias Tejente.Knowledge.Shared.Infrastructure.OpenRouter

  @max_tokens 8000

  @impl true
  def generate(scope, request) do
    payload = %{
      model: OpenRouter.config()[:llm_model],
      messages: [
        %{role: "system", content: system(request)},
        %{role: "user", content: request.prompt}
      ],
      response_format: %{
        type: "json_schema",
        json_schema: %{name: "result", strict: false, schema: request.schema}
      },
      max_tokens: @max_tokens
    }

    with {:ok, json} <-
           OpenRouter.post(scope, "/chat/completions", payload, 120_000,
             operation: request[:operation]
           ),
         do: parse(json)
  end

  defp system(request) do
    examples = request[:examples]

    [
      request[:system],
      "Answer with JSON only, matching this JSON Schema:\n" <> JSON.encode!(request.schema),
      if(examples not in [nil, []], do: "Examples:\n" <> JSON.encode!(examples))
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  defp parse(json) do
    choice = json |> Map.get("choices", []) |> List.first() || %{}

    if choice["finish_reason"] == "length" do
      {:error, "The model's answer was cut off"}
    else
      case text(choice) do
        nil -> {:error, "The model gave an empty answer"}
        text -> decode(text)
      end
    end
  end

  defp decode(text) do
    case JSON.decode(text) do
      {:ok, value} -> {:ok, value}
      {:error, _} -> {:error, "The model's answer is not JSON"}
    end
  end

  defp text(choice) do
    case get_in(choice, ["message", "content"]) do
      content when is_binary(content) ->
        content |> String.trim() |> String.replace(~r/^```(?:json)?\s*|\s*```$/, "") |> blank()

      _ ->
        nil
    end
  end

  defp blank(""), do: nil
  defp blank(text), do: text
end
