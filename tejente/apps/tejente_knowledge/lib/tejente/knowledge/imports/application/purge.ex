defmodule Tejente.Knowledge.Imports.Application.Purge do
  @moduledoc """
  What a failed import, or one whose server died, leaves behind: its rows and contents, purged as those of a
  deleted network (TN10), and its id free again. Only by who holds the fence (NI9).
  """
  alias Tejente.Knowledge.Imports.Domain.Fence
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t(), Fence.t()) :: :ok | :lost
  def run(%Deps{} = d, %Fence{} = fence) do
    with :ok <- d.import_data.take(d.scope, fence) do
      d.import_data.destroy(d.scope, fence, fn -> d.network_data.purge(d.scope) end, fn ->
        contents(d)
      end)
    end
  end

  defp contents(%{vault: nil}), do: :ok
  defp contents(d), do: d.vault.purge(d.scope)
end
