defmodule Tejente.Knowledge.Shared.Application.AskLlm do
  @moduledoc """
  Calls to the language model (ADR-013). The core
  never trusts the output: the task parses it, a bounded number of attempts is
  made, and `nil` comes back instead of bad data. Provider errors and timeouts
  count as failed attempts.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec ask(Deps.t(), module(), map(), pos_integer()) :: term() | nil
  def ask(%Deps{} = d, task, input, attempts \\ 2) do
    Enum.find_value(1..attempts, fn _ -> attempt(d, task, input) end)
  end

  defp attempt(d, task, input) do
    request = %{
      system: task.system(),
      prompt: task.prompt(input),
      schema: task.schema(),
      examples: task.examples(),
      operation: task.version()
    }

    case d.llm.generate(d.scope, request) do
      {:ok, raw} -> task.parse(raw, input)
      {:error, _reason} -> nil
    end
  end
end
