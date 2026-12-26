defmodule Tejente.Knowledge.Shared.Infrastructure.OpenRouterProbe do
  @moduledoc """
  The system check's call to OpenRouter (ON5, ON6): the smallest request each configured model takes, with
  the provider rules of every other call, one attempt and a short timeout. Metered as a call of the instance
  (no network, operation `system_check`, AI1, AI2).

  The same requests test a key a network wants to pay with (AIK2), after asking OpenRouter what that key is;
  those are metered in the network (operation `key_check`).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AiProbe

  alias Tejente.Knowledge.Shared.Infrastructure.{
    OpenRouter,
    OpenRouterDecisions,
    OpenRouterEmbedder
  }

  @timeout 10_000
  @unknown_model ~r/not a valid model|model\b.*\b(not found|not exist|unavailable)|no endpoints|no such model/i

  @impl true
  def probe(model), do: ask(model, nil, operation: "system_check")

  @impl true
  def check_key(scope, secret, models) do
    with :ok <- usable_key(secret),
         do: ask_each(models, scope, operation: "key_check", key: secret)
  end

  # stops at the first that fails; a model that is not configured is not asked
  defp ask_each(models, scope, opts) do
    Enum.reduce_while(models, :ok, fn model, :ok ->
      case ask(model, scope, opts) do
        {:error, reason} -> {:halt, {:error, {model, reason}}}
        _ok_or_disabled -> {:cont, :ok}
      end
    end)
  end

  defp usable_key(secret) do
    case OpenRouter.describe_key(secret, @timeout) do
      {:ok, %{"is_management_key" => true}} -> {:error, {:key, :management_key}}
      {:ok, %{"is_provisioning_key" => true}} -> {:error, {:key, :management_key}}
      {:ok, _data} -> :ok
      {:error, failure} -> {:error, {:key, reason(failure)}}
    end
  end

  defp ask(:llm, scope, opts) do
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
        call(scope, "/chat/completions", payload, opts, fn
          %{"choices" => [%{"message" => %{}} | _]} -> :ok
          _ -> {:error, :failed}
        end)
    end
  end

  defp ask(:judge, scope, opts) do
    payload =
      OpenRouterDecisions.payload(OpenRouterDecisions.model(scope), "Is it OK?", %{
        text: "It is OK.",
        scope: %{}
      })

    call(scope, "/decisions", payload, opts, fn json ->
      if OpenRouterDecisions.usable?(json), do: :ok, else: {:error, :failed}
    end)
  end

  defp ask(:embedding, scope, opts) do
    payload = %{
      model: OpenRouter.config()[:embedding_model],
      input: ["ok"],
      input_type: "document",
      encoding_format: "float"
    }

    # what the embedder would refuse later would leave nothing publishable
    call(scope, "/embeddings", payload, opts, fn json ->
      case OpenRouterEmbedder.usable(json, 1) do
        :ok -> :ok
        {:error, _} -> {:error, :wrong_dimensions}
      end
    end)
  end

  defp call(scope, path, payload, opts, answer) do
    opts = Keyword.put(opts, :attempts, 1)

    case OpenRouter.post_classified(scope, path, payload, @timeout, opts) do
      {:ok, json} ->
        answer.(json)

      # the key was valid a moment ago: a limit of its own, or a permission it lacks
      {:error, _message, {:status, 403, _}} when not is_nil(scope) ->
        {:error, :refused}

      {:error, _message, failure} ->
        {:error, reason(failure)}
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

  defp reason({:moderated, _}), do: :failed

  defp reason({:transport, :timeout}), do: :timeout

  defp reason({:transport, {:failed_connect, details}}) when is_list(details) do
    if Enum.any?(details, &match?({_, _, :timeout}, &1)), do: :timeout, else: :unreachable
  end

  defp reason({:transport, _}), do: :unreachable
end
