defmodule Tejente.Knowledge.Shared.Infrastructure.OpenRouterProbe do
  @moduledoc """
  The system check's call to OpenRouter (ON5, ON6): the smallest request each configured model takes, with
  the provider rules of every other call, one attempt and a short timeout. Metered as a call of the instance
  (no network, operation `system_check`, AI1, AI2).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AiProbe

  alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouter, OpenRouterEmbedder}

  @timeout 10_000
  @unknown_model ~r/not a valid model|model\b.*\b(not found|not exist|unavailable)|no endpoints|no such model/i

  @impl true
  def probe(:llm) do
    case OpenRouter.config()[:llm_model] do
      nil ->
        :disabled

      model ->
        payload = %{
          model: model,
          messages: [%{role: "user", content: "Reply with OK."}],
          max_tokens: 16
        }

        # the text may be empty (a reasoning model spends so few tokens thinking), the message may not miss
        call("/chat/completions", payload, fn
          %{"choices" => [%{"message" => %{}} | _]} -> :ok
          _ -> {:error, :failed}
        end)
    end
  end

  def probe(:embedding) do
    payload = %{
      model: OpenRouter.config()[:embedding_model],
      input: ["ok"],
      input_type: "document",
      encoding_format: "float"
    }

    # what the embedder would refuse later would leave nothing publishable
    call("/embeddings", payload, fn json ->
      case OpenRouterEmbedder.usable(json, 1) do
        :ok -> :ok
        {:error, _} -> {:error, :wrong_dimensions}
      end
    end)
  end

  defp call(path, payload, answer) do
    opts = [attempts: 1, operation: "system_check"]

    case OpenRouter.post_classified(nil, path, payload, @timeout, opts) do
      {:ok, json} -> answer.(json)
      {:error, _message, failure} -> {:error, reason(failure)}
    end
  end

  defp reason({:status, status, _}) when status in [401, 403], do: :rejected_key
  defp reason({:status, 402, _}), do: :no_credit
  defp reason({:status, 404, _}), do: :unknown_model
  defp reason({:status, 408, _}), do: :timeout
  defp reason({:status, 429, _}), do: :rate_limited
  defp reason({:status, status, _}) when status >= 500, do: :provider_error

  defp reason({:status, 400, said}),
    do: if(Regex.match?(@unknown_model, said), do: :unknown_model, else: :failed)

  defp reason({:status, _, _}), do: :failed

  defp reason({:transport, :timeout}), do: :timeout

  defp reason({:transport, {:failed_connect, details}}) when is_list(details) do
    if Enum.any?(details, &match?({_, _, :timeout}, &1)), do: :timeout, else: :unreachable
  end

  defp reason({:transport, _}), do: :unreachable
end
