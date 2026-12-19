defmodule Tejente.Networks.Memberships.Application.ExpireRoles do
  @moduledoc """
  SPRINT-030: background close of role assignments whose `until` has been reached. Access already stops at
  `until` in every read (the configuration filters roles with the network clock); this process only removes
  the expired roles from the memberships, writes `expired` in the assignment history and publishes
  `networks.role.expired.v1` (ids only) in the same transaction. Idempotent and safe to miss: if it never
  runs, access is still closed. `input` may carry `network`; without it every non-deleted network is swept.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.NetworksContracts.RoleExpired

  @spec run(map(), map()) :: {:ok, [map()]} | {:error, term()}
  def run(input \\ %{}, deps \\ deps()) do
    networks =
      case input[:network] do
        nil ->
          deps.repository.list()
          |> Enum.reject(&(&1.status == :deleted))
          |> Enum.map(& &1.id.value)

        id ->
          [id]
      end

    networks
    |> Enum.reduce_while({:ok, []}, fn network, {:ok, acc} ->
      case expire_network(deps, network) do
        {:ok, entries} -> {:cont, {:ok, acc ++ entries}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp expire_network(deps, network) do
    deps.transaction.run(fn ->
      members = deps.memberships.list_locked(network)
      now = deps.clock.utc_now()
      expire_all(deps, network, members, now)
    end)
  end

  defp expire_all(deps, network, members, now) do
    Enum.reduce_while(members, {:ok, []}, fn member, {:ok, acc} ->
      case expire_member(deps, network, member, now) do
        {:ok, entries} -> {:cont, {:ok, acc ++ entries}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp expire_member(deps, network, member, now) do
    {next, expired} = Membership.expire_roles(member, now)

    case expired do
      [] -> {:ok, []}
      _ -> save_expired(deps, network, member, next, expired, now)
    end
  end

  defp save_expired(deps, network, member, next, expired, now) do
    with :ok <- deps.memberships.update(next),
         :ok <- close_history(deps, network, member.actor_id, expired, now),
         :ok <- log(deps, network, member.actor_id, expired, now),
         :ok <-
           deps.event_bus.publish(
             for(
               detail <- expired,
               do: %RoleExpired{
                 network_id: network,
                 role_id: detail.role_id,
                 actor_id: member.actor_id
               }
             )
           ) do
      {:ok,
       for(
         detail <- expired,
         do: %{
           network_id: network,
           actor_id: member.actor_id,
           role_id: detail.role_id,
           until: detail.until
         }
       )}
    end
  end

  # one entry per role that ended, at the moment it ended
  defp log(deps, network, actor_id, expired, now) do
    Enum.reduce_while(expired, :ok, fn detail, :ok ->
      entry = %{
        event: "role.expired",
        by: "system",
        on: actor_id,
        detail: %{"roles" => [detail.role_id]},
        at: detail.until || now
      }

      case Invitations.log(deps, network, entry) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp close_history(deps, network, actor_id, expired, now) do
    Enum.reduce_while(expired, :ok, fn detail, :ok ->
      entry = %{
        network_id: network,
        actor_id: actor_id,
        role_id: detail.role_id,
        action: "expired",
        by: "system",
        reason: detail.reason,
        until: detail.until,
        request_id: nil,
        at: detail.until || now
      }

      case deps.memberships.record_assignment(entry) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
