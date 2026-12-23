defmodule Tejente.Networks.Settings.Application.AnyNetworkMail do
  @moduledoc """
  ML9: whether some active network has a mail of its own that can be read, which makes the recovery of the
  account exist on an installation without mail. Only for the system actor. `input`: `actor`. It says nothing
  of which network.
  """
  alias Tejente.Networks.Networks.Domain.NetworkId
  alias Tejente.Networks.Settings.Application.NetworkMailAccess

  @spec run(map(), map()) :: {:ok, boolean()} | {:error, {:forbidden, :system}}
  def run(input, deps \\ deps())

  def run(%{actor: %{kind: :system}}, deps),
    do: {:ok, Enum.any?(deps.mail_settings.list(), &usable?(&1, deps))}

  def run(_input, _deps), do: {:error, {:forbidden, :system}}

  defp usable?(settings, deps) do
    match?(%{status: :active}, deps.repository.search(NetworkId.new!(settings.network_id))) and
      NetworkMailAccess.secret(settings, deps) != :error
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
