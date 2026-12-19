defmodule Tejente.Networks.Memberships.Application.ListRoleAssignments do
  @moduledoc """
  SPRINT-030: the assignment history of a network for its admin, newest first: who granted, revoked or saw
  a role expire, when, with what reason and until when. `member list` shows it. `input`: `actor`,
  `network`, optional `actor_id`, `role_id`, `limit`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations

  @limit 200

  @spec run(map(), map()) :: {:ok, [map()]} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps) do
      filters =
        [
          actor_id: input[:actor_id],
          role_id: input[:role_id],
          limit: input[:limit] || @limit
        ]
        |> Enum.reject(fn {_key, value} -> is_nil(value) end)

      entries =
        for h <- deps.memberships.assignment_history(network.id.value, filters),
            do:
              Map.take(h, [
                :id,
                :actor_id,
                :role_id,
                :action,
                :by,
                :reason,
                :until,
                :at
              ])

      {:ok, entries}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
