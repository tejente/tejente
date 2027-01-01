defmodule Tejente.Networks.Networks.Application.ReadPackageRows do
  @moduledoc """
  What of a network the export of a whole one takes from `networks` (NX3): for the process that prepares it,
  after an administrator asked (the system actor only). A deleted network has nothing.
  """
  alias Tejente.Networks.Networks.Domain.NetworkId
  alias Tejente.Shared.Actor

  @spec collections(map()) :: [String.t()]
  def collections(deps \\ deps()), do: deps.package_rows.collections()

  @spec run(map(), map()) ::
          {:ok, %{collections: [{String.t(), [map()]}], accounts: map()}}
          | {:error, :forbidden | :not_found}
  def run(input, deps \\ deps())

  def run(%{actor: %Actor{kind: :system}, network: network}, deps) do
    with {:ok, id} <- NetworkId.new(network),
         %{status: status} when status != :deleted <- deps.repository.search(id) do
      {:ok, deps.package_rows.read(id.value)}
    else
      _ -> {:error, :not_found}
    end
  end

  def run(_input, _deps), do: {:error, :forbidden}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
