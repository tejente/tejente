defmodule Tejente.Knowledge.Shared.Application.ProbeAi do
  @moduledoc """
  ON5, ON6: asks the language model and the embedder once each and says what every one answered. One run at a
  time in the installation (one application server, INS1); it runs outside any transaction, since it calls
  an external service. An adapter that raises is a failure with no detail: an exception may carry a request,
  and a request carries the key.
  """
  @type answer :: :ok | :disabled | {:error, atom()}

  @spec run(%{ai: module()}) :: %{llm: answer(), embedding: answer()}
  def run(%{ai: ai}) do
    one_at_a_time(fn -> %{llm: ask(ai, :llm), embedding: ask(ai, :embedding)} end)
  end

  defp ask(ai, model) do
    ai.probe(model)
  rescue
    _ -> {:error, :failed}
  catch
    _, _ -> {:error, :failed}
  end

  defp one_at_a_time(fun), do: :global.trans({__MODULE__, self()}, fun, [node()])
end
