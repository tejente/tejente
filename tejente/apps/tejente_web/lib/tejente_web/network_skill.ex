defmodule TejenteWeb.NetworkSkill do
  @moduledoc """
  SS6–SS11 (ADR-084): what the web knows to ensure the skill of a network (its name and description, the
  address it is served at), put into `EnsureSystemSkill`. A failure is logged and returned, never raised:
  it stops neither the boot nor the creation of a network.
  """
  alias Tejente.Knowledge.Shared.Domain.NetworkConfig
  alias Tejente.Knowledge.Skills.Application.EnsureSystemSkill
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, Endpoint, Mail}

  require Logger

  @doc "Publishes the skill of `network_id` when it is missing or its text changed."
  @spec ensure(String.t()) :: :ok | {:error, term()}
  def ensure(network_id) do
    with {:ok, %{status: :active} = network} <- LoadNetworkConfig.run(network_id),
         {:ok, _} <- publish(network_id, network) do
      :ok
    else
      {:ok, %{status: _not_active}} -> :ok
      {:error, reason} -> failed(network_id, reason)
    end
  rescue
    exception -> failed(network_id, Exception.message(exception))
  catch
    kind, reason -> failed(network_id, {kind, reason})
  end

  @doc "What the skill of `network_id` is rendered with: its name, address and description now."
  @spec render_input(String.t()) :: map()
  def render_input(network_id) do
    {:ok, network} = LoadNetworkConfig.run(network_id)
    render_input(network_id, network)
  end

  defp render_input(network_id, network),
    do: %{
      network_name: network.name,
      network_url: "#{base_url()}/n/#{network_id}",
      description: network.description
    }

  @doc "Base of the absolute links: the public URL, else the endpoint's."
  def base_url, do: if(Mail.public_url() == "", do: Endpoint.url(), else: Mail.public_url())

  defp publish(network_id, network) do
    deps = Composition.deps(network_id, %NetworkConfig{}, caller: %{actor: "system"})

    input = Map.put(render_input(network_id, network), :actor, Actor.system())
    EnsureSystemSkill.run(deps, input)
  end

  defp failed(network_id, reason) do
    Logger.warning("network skill of #{network_id} not ensured: #{inspect(reason)}")
    {:error, reason}
  end
end
