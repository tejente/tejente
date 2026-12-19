defmodule Tejente.Networks.Settings.Application.UpdateAreaVisibility do
  @moduledoc """
  DS1 (ADR-068): the owner of an area, or an admin of the network, sets the visibility level of that area
  for whoever has no permission on it: `invisible` (it does not exist for them), `discoverable` (it is a
  door) or `open` (it is read). Who asks never changes it. A sub-area is never more open than its parent
  (the rule of SPRINT-029, checked by `Matrix.visibility_change/4`), and the change is kept in the history
  with who, when, why and what changed. Nothing is published and nothing is migrated: the level is already
  stored beside the matrix of the roles.

  To whoever is neither the admin of the network nor the owner of the area, an area they do not own does
  not exist: the refusal is the same, with the same words, whether the area is there or not, and it never
  names its owner. Only the admin is told that an area does not exist (`{:not_found, :area, id}`).

  `input`: `actor`, `network`, `area_id`, `visibility`, optional `reason`. Returns
  `{:ok, %{area: map(), visibility: String.t()}}`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.Lifecycle
  alias Tejente.Networks.Roles.Domain.Matrix
  alias Tejente.Networks.Settings.Domain.Settings
  alias Tejente.Shared.Actor

  @action "area_visibility"

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, id} <- Lifecycle.parse_id(input[:network]),
         {:ok, network} <- Lifecycle.find(deps, id),
         :ok <- Invitations.not_deleted(network),
         {:ok, member} <- member(input[:actor], network.id.value, deps),
         area = Enum.find(settings(deps, network.id.value).areas, &(&1["id"] == input[:area_id])),
         :ok <- allowed(member, area, input[:area_id], deps),
         {:ok, _next} <- change(deps, network.id.value, area, input[:visibility]) do
      deps.transaction.run(fn -> save(deps, network.id.value, member, area, input) end)
    end
  end

  # The membership of the person who acts (the key acts for its owner): an unknown one is not a member.
  defp member(%{kind: kind} = actor, network, deps) when kind in [:user, :agent] do
    case deps.memberships.search(Actor.principal_id(actor), network) do
      nil -> {:error, :not_member}
      member -> {:ok, member}
    end
  end

  defp member(_actor, _network, _deps), do: {:error, :not_member}

  # Who may set it: the admin of the network, or a person holding the owner role of the area. The area is
  # looked up before this, but never answered before it: to anybody else the same refusal stands for an
  # area that is not theirs and for one that does not exist, so `manage_areas` is no oracle of what
  # exists or of who owns it (ADR-068).
  defp allowed(member, area, area_id, deps) do
    cond do
      member.admin and is_nil(area) -> {:error, {:not_found, :area, area_id}}
      member.admin -> :ok
      owns?(member, area, deps) -> :ok
      true -> {:error, {:forbidden, :area_visibility}}
    end
  end

  defp owns?(_member, nil, _deps), do: false

  defp owns?(member, area, deps) do
    member.kind == :person and
      area["owner"] in Membership.active_roles(member, deps.clock.utc_now())
  end

  defp change(deps, network, area, value) do
    Matrix.visibility_change(
      settings(deps, network).areas,
      deps.roles.visibility(network),
      area["id"],
      value
    )
  end

  defp save(deps, network, member, area, input) do
    value = input[:visibility]

    if deps.roles.visibility(network)[area["id"]] != value do
      :ok = deps.roles.put_visibility(network, area["id"], value)

      :ok =
        deps.roles.record(%{
          network_id: network,
          role_id: area["owner"],
          actor_id: member.actor_id,
          action: @action,
          reason: reason(input[:reason]),
          changes: %{"visibility" => [%{"area" => area["id"], "visibility" => value}]},
          request_id: nil,
          at: deps.clock.utc_now()
        })
    end

    {:ok, %{area: area, visibility: value}}
  end

  defp settings(deps, network), do: deps.settings.search(network) || Settings.new(network, %{})

  defp reason(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> String.slice(trimmed, 0, 500)
    end
  end

  defp reason(_), do: nil

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
