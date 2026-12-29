defmodule TejenteWeb.NoticeEdge do
  @moduledoc """
  What a notice to an external system needs from the edge (ADR-142): the name of the network, the names of
  its members, which the knowledge never holds, and the address of the page of a case. Names only: no
  e-mail address is read here.
  """
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.NoticeEdge

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Directory, SignedLinks}

  @impl true
  def network(%Scope{network_id: id}) do
    case LoadNetworkConfig.run(id) do
      {:ok, %{name: name}} -> %{id: id, name: name}
      _ -> %{id: id, name: id}
    end
  end

  @impl true
  def names(%Scope{network_id: id}), do: Directory.names(Actor.system(), id)

  @impl true
  def base_url(_scope), do: SignedLinks.base()

  @impl true
  def case_link(%Scope{network_id: id}, case_id),
    do: SignedLinks.base() <> "/n/#{id}/cases/#{case_id}"
end
