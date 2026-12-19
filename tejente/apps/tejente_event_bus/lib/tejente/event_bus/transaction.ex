defmodule Tejente.EventBus.Transaction do
  @moduledoc """
  Builds a `Tejente.Shared.Transaction` adapter over an Ecto repo:

      defmodule MyCtx.Shared.Infrastructure.Transaction do
        use Tejente.EventBus.Transaction, repo: MyCtx.Shared.Infrastructure.Repo
      end

  `{:error, reason}` returned by the function rolls everything back (aggregate
  rows and outbox rows) and is returned as is. Nested calls join the outer
  transaction.
  """
  defmacro __using__(opts) do
    repo = Keyword.fetch!(opts, :repo)

    quote do
      @behaviour Tejente.Shared.Transaction

      @impl true
      def run(fun) when is_function(fun, 0),
        do: Tejente.EventBus.Transaction.run(unquote(repo), fun)
    end
  end

  @doc false
  def run(repo, fun) do
    result =
      repo.transaction(fn ->
        case fun.() do
          :ok -> :ok
          {:ok, value} -> {:ok, value}
          {:error, reason} -> repo.rollback(reason)
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:ok, {:ok, value}} -> {:ok, value}
      {:error, reason} -> {:error, reason}
    end
  end
end
