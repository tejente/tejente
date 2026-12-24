defmodule Tejente.Networks.Settings.Application.AnyNetworkMail do
  @moduledoc """
  ML8, ML9: whether some active network has a mail of its own that can be read, which makes the recovery of
  the account exist on an installation without mail. Only for the system actor. `input`: `actor` and, to ask
  about one network only, `network`. Without it, it says nothing of which network.
  """
  alias Tejente.Networks.Networks.Domain.NetworkId
  alias Tejente.Networks.Settings.Application.NetworkMailAccess

  @spec run(map(), map()) :: {:ok, boolean()} | {:error, {:forbidden, :system}}
  def run(input, deps \\ deps())

  def run(%{actor: %{kind: :system}} = input, deps),
    do: {:ok, Enum.any?(candidates(input, deps), &usable?(&1, deps))}

  def run(_input, _deps), do: {:error, {:forbidden, :system}}

  defp candidates(%{network: network}, deps), do: List.wrap(deps.mail_settings.get(network))
  defp candidates(_input, deps), do: deps.mail_settings.list()

  defp usable?(settings, deps) do
    match?(%{status: :active}, deps.repository.search(NetworkId.new!(settings.network_id))) and
      NetworkMailAccess.secret(settings, deps) != :error
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
