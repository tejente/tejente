defmodule Tejente.Knowledge.Imports.Application.Open do
  @moduledoc """
  The one step that opens an imported network (NI9): its contents are all in the vault and its rows all there,
  as the manifest counts them, and nobody deleted it meanwhile. `activate` makes it exist in `networks` while
  the network stays locked here.
  """
  alias Tejente.Knowledge.Imports.Application.Batches
  alias Tejente.Knowledge.Imports.Domain.Fence
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t(), term(), Fence.t(), (-> result)) ::
          result | :lost | :deleted | :incomplete
        when result: term()
  def run(%Deps{} = d, package, %Fence{} = fence, activate) do
    case Batches.reduce(package, "knowledge.files", :ok, &stored(d, &1, &2)) do
      {:ok, :ok} ->
        d.import_data.open(d.scope, fence, package.manifest.collections, activate)

      {:error, _} ->
        :incomplete
    end
  end

  defp stored(d, lines, :ok) do
    if Enum.all?(lines, &d.vault.exists?(d.scope, "vault_" <> &1["sha256"])),
      do: {:ok, :ok},
      else: {:error, :incomplete}
  end
end
