defmodule Tejente.Networks.Settings.Application.LoadNetworkMail do
  @moduledoc """
  ML7: what the web needs to send a message of a network. Only for the system actor. `input`: `actor`,
  `network`.

  `{:ok, :none}` when the network has no mail of its own; `{:ok, {:ready, delivery}}`; or
  `{:ok, {:unreadable, revision}}` when its secret cannot be read any more.
  """
  alias Tejente.Networks.Settings.Application.NetworkMailAccess

  @spec run(map(), map()) :: {:ok, term()} | {:error, {:forbidden, :system}}
  def run(input, deps \\ deps())

  def run(%{actor: %{kind: :system}, network: network}, deps) do
    case deps.mail_settings.get(network) do
      nil ->
        {:ok, :none}

      settings ->
        case NetworkMailAccess.secret(settings, deps) do
          :error -> {:ok, {:unreadable, settings.updated_at}}
          :none -> {:ok, {:ready, NetworkMailAccess.delivery(settings, nil)}}
          {:ok, plain} -> {:ok, {:ready, NetworkMailAccess.delivery(settings, plain)}}
        end
    end
  end

  def run(_input, _deps), do: {:error, {:forbidden, :system}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
