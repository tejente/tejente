defmodule Tejente.Knowledge.Work.Application.NotifyDependencies do
  @moduledoc """
  work_dependencies (SPRINT-144, WK36): background process. Tells what was cut short between a closing and its
  notice (`Unblock`), at most 100 works of a network at a time. Safe to re-run and to run on two servers.

  Returns `{:ok, %{told: [work_id]}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Unblock

  @batch 100

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}) do
    Context.run(fn ->
      due = d.dependencies.due(d.scope, @batch)
      # who is told is written as told: decided with the configuration of now (PF13)
      d = if due == [], do: d, else: Deps.current(d)
      %{told: Enum.filter(due, &Unblock.safely(d, &1))}
    end)
  end
end
