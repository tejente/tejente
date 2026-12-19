defmodule Tejente.Networks.Memberships.Application.NetworkAdmin do
  @moduledoc """
  Who may administer a network (MB1, ADR-032, ADR-035): a **user** whose membership in that network has
  `admin`, or an **agent key** acting on behalf of that user. It is read from the membership on every
  call, never from what the caller says about itself: taking `admin` away takes effect on the key's next
  call, and the flag is never stored on the key. It is a different thing from the instance admin (no
  membership, creates and suspends networks) and from domain roles (the admin reads claims only through
  its own roles).
  """
  alias Tejente.Shared.Actor

  @doc "The membership of the calling admin (or of the person behind the key), or `{:error, {:forbidden, :network_admin}}`."
  @spec authorize(map(), String.t(), map()) ::
          {:ok, struct()} | {:error, {:forbidden, :network_admin}}
  def authorize(%{kind: kind} = actor, network, deps) when kind in [:user, :agent] do
    case deps.memberships.search(Actor.principal_id(actor), network) do
      %{admin: true} = member -> {:ok, member}
      _ -> {:error, {:forbidden, :network_admin}}
    end
  end

  def authorize(_actor, _network, _deps), do: {:error, {:forbidden, :network_admin}}
end
