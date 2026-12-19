defmodule Tejente.Knowledge.Cases.Domain.Flow do
  @moduledoc """
  Which phase follows the one a case is on (WF13, WF14): a function of the phases of its version, how the work
  of the phase was closed and, where the phase asks a question, the answer. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Domain.Phase

  @answers ~w(yes no)

  @type step :: {:phase, Phase.t()} | :end | :stay

  @spec next([Phase.t()], String.t(), atom(), String.t() | nil) ::
          {:ok, step()} | {:error, DomainError.t()}
  def next(phases, current, outcome, branch) do
    phase = find(phases, current)

    cond do
      outcome != :done -> unasked(branch, :stay, "A branch goes with a phase closed as done")
      phase.branches not in [nil, []] -> answer(phases, phase, branch)
      true -> unasked(branch, to(phases, phase.next), "Phase #{current} asks no yes/no question")
    end
  end

  @doc "The phase with that name."
  def find(phases, name), do: Enum.find(phases, &(&1.name == name))

  @doc "The answers the phase asks to choose from, or an empty list."
  def answers(%Phase{branches: branches}) when branches in [nil, []], do: []
  def answers(%Phase{}), do: @answers

  defp answer(phases, phase, branch) when branch in @answers do
    %{} = chosen = Enum.find(phase.branches, &(&1[:answer] == branch))
    {:ok, to(phases, chosen[:to])}
  end

  defp answer(_phases, phase, _branch),
    do: error(:branch_required, "Phase #{phase.name} asks a question: give branch yes or no")

  defp unasked(nil, step, _message), do: {:ok, step}
  defp unasked(_branch, _step, message), do: error(:invalid_input, message)

  defp to(_phases, nil), do: :end
  defp to(phases, name), do: {:phase, find(phases, name)}

  defp error(code, message), do: {:error, DomainError.new(code, message)}
end
