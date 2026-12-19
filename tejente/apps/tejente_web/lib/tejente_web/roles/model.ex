defmodule TejenteWeb.Roles.Model do
  @moduledoc """
  The role model of a network as the web's `role effective` and `role preview` read it (SPRINT-031): a
  read-only snapshot from `Tejente.Networks.Roles.Application.AccessModel` turned into the `NetworkConfig` that
  `knowledge` reads, and the one calculation of `EffectiveLevel` for every level it answers. Changes are
  simulated on copies of the snapshot, never written.
  """
  alias Tejente.Knowledge.Shared.Domain.{EffectiveLevel, NetworkConfig}
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Domain.Matrix

  @type state :: %{
          required(:areas) => [map()],
          required(:roles) => [Tejente.Networks.Roles.Domain.Role.t()],
          required(:cells) => %{{String.t(), String.t()} => String.t()},
          required(:visibility) => %{String.t() => String.t()},
          required(:members) => [Membership.t()],
          required(:now) => DateTime.t()
        }

  @doc """
  The validated configuration of a snapshot, with the active roles at its clock. A snapshot may carry
  `grants`, the access grants in force (ADR-069), already cut at the clock of the network's knowledge.
  """
  @spec config(state()) :: {:ok, NetworkConfig.t()} | {:error, [String.t()]}
  def config(state) do
    with {:ok, config} <- parsed(state) do
      {:ok, %{config | grants: Map.get(state, :grants, %{})}}
    end
  end

  defp parsed(%{areas: []} = state) do
    {:ok, %NetworkConfig{actors: actors(state.members, state.now)}}
  end

  defp parsed(state) do
    cells = Matrix.role_cells(state.areas, state.roles, state.cells, state.visibility)
    visibility = Matrix.restricted(state.areas, state.visibility)

    NetworkConfig.parse(%{
      "areas" => state.areas,
      "actors" =>
        for m <- state.members do
          %{
            "id" => m.actor_id,
            "kind" => Atom.to_string(m.kind),
            "roles" => Membership.active_roles(m, state.now)
          }
        end,
      "defaults" => %{},
      "matrix" => %{
        "cells" => cells,
        "visibility" => visibility,
        "closed" => Matrix.closed(state.visibility)
      }
    })
  end

  defp actors(members, now) do
    Map.new(members, fn m ->
      {m.actor_id, %{id: m.actor_id, kind: m.kind, roles: Membership.active_roles(m, now)}}
    end)
  end

  @doc "The effective level (`EffectiveLevel`, the one calculation of SPRINT-029) of `actor_id` per area."
  @spec levels(NetworkConfig.t(), String.t(), [Tejente.Knowledge.Shared.Domain.Area.t()]) :: %{
          String.t() => EffectiveLevel.level() | nil
        }
  def levels(%NetworkConfig{} = config, actor_id, areas) do
    case Map.fetch(config.actors, actor_id) do
      {:ok, actor} -> Map.new(areas, &{&1.id, EffectiveLevel.level(config, actor, &1)})
      :error -> Map.new(areas, &{&1.id, nil})
    end
  end

  @doc "A level as the tool names it: `none`, `read`, `propose`, `write`, `decide` or `owner`."
  @spec level_name(EffectiveLevel.level() | nil) :: String.t()
  def level_name(nil), do: "none"
  def level_name(level) when is_binary(level), do: level
  def level_name(level), do: Atom.to_string(level)

  @doc "The visibility of an area as it really applies in the configuration."
  @spec visibility(NetworkConfig.t(), Tejente.Knowledge.Shared.Domain.Area.t()) :: String.t()
  def visibility(%NetworkConfig{} = config, area) do
    case Map.get(config.area_visibility, area.id) do
      nil -> if(area.policy.default_visibility == "public", do: "open", else: "invisible")
      value -> Atom.to_string(value)
    end
  end

  @doc "The ISO 8601 end of a role assignment, or `nil` when it has none."
  @spec until(Membership.t(), String.t()) :: String.t() | nil
  def until(%Membership{} = member, role) do
    case Membership.role_until(member, role) do
      %DateTime{} = at -> DateTime.to_iso8601(at)
      _other -> nil
    end
  end
end
