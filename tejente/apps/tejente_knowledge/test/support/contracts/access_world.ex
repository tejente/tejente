defmodule Tejente.Knowledge.Test.Contracts.AccessWorld do
  @moduledoc """
  One network configuration (areas, actors, matrix, visibility, grants, delegations) in the two forms the
  access contract needs (CT3): the world of the in-memory doubles, and the `NetworkConfig` the Ecto-side
  adapters (`ConfigAccessControl`, `ConfigAreaRegistry`) read from the scope. Both answer `%{access, areas,
  scope}`.

  Dates that must be "ended" or "in force" are far in the past or the future, so the answer does not depend on
  which clock each adapter reads.
  """
  alias Tejente.Knowledge.AccessRequests.Domain.AccessGrant
  alias Tejente.Knowledge.Shared.Domain.{Area, NetworkConfig, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure.{ConfigAccessControl, ConfigAreaRegistry}
  alias Tejente.Knowledge.Test.Fixture

  @past ~U[2020-01-01 00:00:00Z]
  @future ~U[2099-01-01 00:00:00Z]

  def areas do
    [
      %Area{
        id: "regulations",
        owner: "role:technical-architect",
        policy: Fixture.policy(level: :protected)
      },
      %Area{
        id: "facades",
        parent: "regulations",
        owner: "role:site-manager",
        policy: Fixture.policy([])
      },
      %Area{
        id: "windows",
        parent: "facades",
        owner: "role:site-manager",
        policy: Fixture.policy([])
      },
      %Area{
        id: "building-solutions",
        owner: "role:site-manager",
        steward: "role:quality-lead",
        policy:
          Fixture.policy(
            delegations: [
              %{to: "agent:prices", actions: ["renew"]},
              %{to: "agent:minutes", actions: ["approve"], until: @future},
              %{to: "agent:minutes", actions: ["retire"], until: @past}
            ]
          )
      },
      %Area{id: "projects", owner: "role:partner", policy: Fixture.policy(level: :open)},
      %Area{
        id: "secret",
        owner: "role:partner",
        policy: Fixture.policy(default_visibility: "role:partner")
      },
      %Area{
        id: "lab",
        owner: "role:partner",
        policy: Fixture.policy(default_visibility: "role:partner")
      },
      %Area{
        id: "open-lab",
        owner: "role:partner",
        policy: Fixture.policy(default_visibility: "role:partner")
      },
      %Area{
        id: "wiki",
        owner: "role:partner",
        policy: Fixture.policy(default_visibility: "public")
      },
      %Area{
        id: "archive",
        owner: "role:partner",
        steward: "role:keeper",
        policy: Fixture.policy([])
      }
    ]
  end

  def actors do
    Fixture.actors() ++
      [
        %{id: "boss", kind: :person, roles: ["role:admin"], admin: true},
        %{id: "cora", kind: :person, roles: ["role:analyst"]},
        %{id: "agent:cora", kind: :agent, roles: ["role:analyst"]}
      ]
  end

  def access do
    %{
      role_cells: %{
        {"role:analyst", "regulations"} => :decide,
        {"role:analyst", "secret"} => :read,
        {"role:analyst", "projects"} => :propose
      },
      area_visibility: %{"lab" => :discoverable, "open-lab" => :open, "wiki" => :invisible},
      closed_areas: [],
      role_catalog: ["role:archivist"],
      key_ceilings: %{"ana" => :read, "agent:cora" => :propose},
      grants: [
        grant("g1", "pedro", "secret", :read, nil),
        grant("g2", "rosa", "secret", :read, @past),
        grant("g3", "pedro", "facades", :propose, @future)
      ]
    }
  end

  defp grant(id, who, area, level, until) do
    %AccessGrant{
      id: id,
      area: area,
      beneficiary: who,
      level: level,
      until: until,
      granted_by: "luis",
      granted_at: ~U[2026-12-01 10:00:00Z],
      request: "request_" <> id
    }
  end

  @doc "The world of the in-memory doubles."
  def memory do
    access = access()
    w = Fixture.setup(areas: areas(), actors: actors(), access: Map.delete(access, :grants))
    tx = Fixture.tx(w.d)
    for g <- access.grants, do: :ok = w.d.access_requests.save_grant(tx, g)
    %{access: w.d.access, areas: w.d.areas, scope: w.d.scope}
  end

  @doc "The configuration the Ecto-side adapters read."
  def config do
    access = access()

    grants =
      access.grants
      |> Enum.reject(&(&1.until && DateTime.compare(&1.until, DateTime.utc_now()) != :gt))
      |> Enum.group_by(& &1.beneficiary)

    config = %NetworkConfig{
      areas: areas(),
      actors: Map.new(actors(), &{&1.id, &1}),
      role_cells: access.role_cells,
      area_visibility: access.area_visibility,
      closed_areas: access.closed_areas,
      role_catalog: access.role_catalog,
      key_ceilings: access.key_ceilings,
      grants: grants
    }

    %{
      access: ConfigAccessControl,
      areas: ConfigAreaRegistry,
      scope: Scope.new(Fixture.network(), config)
    }
  end
end
