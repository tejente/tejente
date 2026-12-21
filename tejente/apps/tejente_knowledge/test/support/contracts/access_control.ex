defmodule Tejente.Knowledge.Test.Contracts.AccessControlContract do
  @moduledoc """
  `AccessControl` and `AreaRegistry` (CT3): the in-memory doubles against `ConfigAccessControl` and
  `ConfigAreaRegistry`, over the same network configuration (`AccessWorld`). The test module defines
  `access_world/0`, answering `%{access, areas, scope}`.
  """

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        describe "AreaRegistry" do
          test "CT3 gives an area with its effective policy, or nil" do
            w = access_world()

            assert %{
                     id: "secret",
                     owner: "role:partner",
                     policy: %{default_visibility: "role:partner"}
                   } =
                     w.areas.get(w.scope, "secret")

            assert %{id: "facades", parent: "regulations"} = w.areas.get(w.scope, "facades")
            assert w.areas.get(w.scope, "nope") == nil
          end

          test "CT3 gives every area, or a root with its descendants, depth first" do
            w = access_world()
            ids = fn root -> w.scope |> w.areas.tree(root) |> Enum.map(& &1.id) end

            assert Enum.sort(ids.(nil)) ==
                     ~w(archive building-solutions facades lab open-lab projects regulations secret wiki windows)

            assert ids.("regulations") == ~w(regulations facades windows)
            assert ids.("facades") == ~w(facades windows)
            assert ids.("windows") == ~w(windows)
            assert ids.("nope") == []
          end
        end
      end,
      quote location: :keep do
        describe "AccessControl actors and roles" do
          test "CT3 resolves an actor of the network, with its network administrator flag, or says it is unknown" do
            w = access_world()

            assert {:ok, %{id: "luis", kind: :person, roles: ["role:technical-architect"]}} =
                     w.access.resolve(w.scope, "luis")

            assert {:ok, %{id: "boss", admin: true}} = w.access.resolve(w.scope, "boss")

            assert {:ok, %{id: "agent:prices", kind: :agent}} =
                     w.access.resolve(w.scope, "agent:prices")

            refute w.access.resolve(w.scope, "luis") |> elem(1) |> Map.get(:admin, false)
            assert w.access.resolve(w.scope, "nobody") == {:error, :unknown_actor}
          end

          test "CT3 lists every actor of the network" do
            w = access_world()

            assert w.scope |> w.access.actors() |> Enum.map(& &1.id) |> Enum.sort() ==
                     ~w(agent:cora agent:minutes agent:prices ana boss cora eva luis marta pedro rosa)
          end

          test "CT3 knows a role when the catalog lists it, somebody holds it or an area names it" do
            w = access_world()
            role? = &w.access.role?(w.scope, &1)

            # held by an actor (and the owner of an area)
            assert role?.("role:partner")
            assert role?.("role:auditor")
            # in the catalog only
            assert role?.("role:archivist")
            # named by the steward of an area only
            assert role?.("role:keeper")
            refute role?.("role:ghost")
          end

          test "CT3 lets only the auditor role read the query log" do
            w = access_world()
            {:ok, eva} = w.access.resolve(w.scope, "eva")
            {:ok, luis} = w.access.resolve(w.scope, "luis")
            assert w.access.can_audit?(w.scope, eva)
            refute w.access.can_audit?(w.scope, luis)
          end
        end
      end,
      quote location: :keep do
        describe "AccessControl levels" do
          test "CT3 gives the owner of an area the owner level, and an agent with the owner's role nothing of it" do
            w = access_world()
            assert level(w, "luis", "regulations") == :owner
            assert level(w, "marta", "projects") == :owner
            assert level(w, "agent:minutes", "building-solutions") == nil
          end

          test "CT3 lets persons in by the audience of the area, and agents only when it names a role they hold" do
            w = access_world()
            # internal: persons
            assert level(w, "pedro", "regulations") == :write
            assert level(w, "agent:prices", "regulations") == nil
            # a role
            assert level(w, "marta", "secret") == :owner
            assert level(w, "eva", "secret") == nil
            assert level(w, "luis", "secret") == nil
            # public: everybody
            assert w.access.level(w.scope, %{id: "x", kind: :person, roles: []}, "nope") == nil
          end

          test "CT3 adds what the matrix gives a role, and a person holding two sources has the highest" do
            w = access_world()
            assert level(w, "cora", "regulations") == :decide
            assert level(w, "cora", "secret") == :read
            assert level(w, "cora", "projects") == :write
            assert level(w, "agent:cora", "secret") == :read
            assert level(w, "agent:cora", "regulations") == :propose
          end

          test "CT3 caps the level of an agent key by its ceiling" do
            w = access_world()
            assert level(w, "agent:cora", "regulations") == :propose
            assert level(w, "ana", "building-solutions") == :read
            assert level(w, "ana", "regulations") == :read
            assert level(w, "ana", "facades") == :read
          end

          test "CT3 gives the level of a grant in force where it reaches, not one that ended" do
            w = access_world()
            assert level(w, "pedro", "secret") == :read
            assert level(w, "rosa", "secret") == nil
            assert level(w, "pedro", "facades") == :write
            assert level(w, "pedro", "windows") == :write
          end

          test "CT3 does not give a network administrator more than its roles give" do
            w = access_world()
            assert level(w, "boss", "regulations") == :write
            assert level(w, "boss", "secret") == nil
            refute can_see?(w, "boss", "secret", "role:partner")
            refute can_decide?(w, "boss", "regulations", "approve")
          end

          test "CT3 follows the visibility set by hand: open for all, discoverable and invisible take away what the audience implies" do
            w = access_world()
            # open: everyone enters
            assert level(w, "pedro", "open-lab") == :write
            assert level(w, "agent:prices", "open-lab") == :write

            # discoverable and invisible keep the audience that names a role, and drop public and internal
            assert level(w, "marta", "lab") == :owner
            assert level(w, "pedro", "lab") == nil
            assert level(w, "pedro", "wiki") == nil
            assert level(w, "marta", "wiki") == :owner
          end
        end
      end,
      quote location: :keep do
        describe "AccessControl visibility" do
          test "CT3 lets an actor see an item when the area and the claim allow it" do
            w = access_world()
            # internal area: persons see internal and public items, not those of a role they lack
            assert can_see?(w, "pedro", "regulations", "internal")
            assert can_see?(w, "pedro", "regulations", "public")
            refute can_see?(w, "pedro", "regulations", "role:partner")
            assert can_see?(w, "marta", "projects", "role:partner")
            refute can_see?(w, "agent:prices", "regulations", "internal")
            refute can_see?(w, "agent:minutes", "projects", "role:site-manager")
          end

          test "CT3 lets who answers for an area read all of it, and a person with a decide cell too" do
            w = access_world()
            assert can_see?(w, "luis", "regulations", "role:partner")
            assert can_see?(w, "marta", "secret", "role:auditor")
            assert can_see?(w, "cora", "regulations", "role:auditor")
            refute can_see?(w, "agent:cora", "regulations", "role:auditor")
          end

          test "CT3 does not let an item of an area that does not exist be seen" do
            w = access_world()
            refute can_see?(w, "luis", "nope", "public")
          end

          test "CT3 ignores the context of an item" do
            w = access_world()
            {:ok, pedro} = w.access.resolve(w.scope, "pedro")

            item = fn context ->
              %{area: "regulations", context: context, visibility: "internal"}
            end

            assert w.access.can_see?(w.scope, pedro, item.([])) ==
                     w.access.can_see?(w.scope, pedro, item.(["a", "b"]))

            assert w.access.can_see?(w.scope, pedro, item.(["a", "b"]))
          end

          test "CT3 lets a grant in force read an area, the claims of its own audience only" do
            w = access_world()
            assert can_see?(w, "pedro", "facades", "internal")
            refute can_see?(w, "rosa", "secret", "role:partner")
            assert can_see?(w, "pedro", "secret", "role:partner")
            refute can_see?(w, "pedro", "secret", "role:auditor")
            refute can_see?(w, "eva", "secret", "role:partner")
          end

          test "CT3 gives a role cell the area, claims of the audience of the area, or the ones the role names" do
            w = access_world()
            assert can_see?(w, "cora", "secret", "role:partner")
            refute can_see?(w, "cora", "secret", "role:auditor")
            assert can_see?(w, "cora", "projects", "internal")
          end

          test "CT3 follows visibility set by hand when it decides what is seen" do
            w = access_world()
            assert can_see?(w, "pedro", "open-lab", "role:partner")
            refute can_see?(w, "pedro", "lab", "role:partner")
            refute can_see?(w, "pedro", "wiki", "public")
            assert can_see?(w, "marta", "wiki", "public")
          end
        end
      end,
      quote location: :keep do
        describe "AccessControl doors" do
          test "CT3 shows a discoverable area as a door to who cannot read it" do
            w = access_world()
            assert door?(w, "pedro", "lab")
            assert door?(w, "agent:prices", "lab")
            refute door?(w, "marta", "lab")
          end

          test "CT3 shows no door for an invisible area, an open one, an ordinary one or one that does not exist" do
            w = access_world()
            refute door?(w, "pedro", "wiki")
            refute door?(w, "pedro", "open-lab")
            refute door?(w, "pedro", "secret")
            refute door?(w, "pedro", "regulations")
            refute door?(w, "pedro", "nope")
          end
        end

        describe "AccessControl deciding" do
          test "CT3 lets the owner decide, and an agent with the owner's role not" do
            w = access_world()
            assert can_decide?(w, "luis", "regulations", "approve")
            assert can_decide?(w, "ana", "building-solutions", "approve")
            refute can_decide?(w, "agent:minutes", "projects", "approve")
            refute can_decide?(w, "pedro", "regulations", "approve")
            refute can_decide?(w, "luis", "building-solutions", "approve")
            refute can_decide?(w, "luis", "nope", "approve")
          end

          test "CT3 lets a person with a decide cell decide, and not an agent with the same role" do
            w = access_world()
            assert can_decide?(w, "cora", "regulations", "approve")
            refute can_decide?(w, "cora", "secret", "approve")
            refute can_decide?(w, "agent:cora", "regulations", "approve")
          end

          test "CT3 lets a delegation decide only the actions it names, and while it lasts" do
            w = access_world()
            assert can_decide?(w, "agent:prices", "building-solutions", "renew")
            refute can_decide?(w, "agent:prices", "building-solutions", "approve")
            refute can_decide?(w, "agent:prices", "regulations", "renew")
            assert can_decide?(w, "agent:minutes", "building-solutions", "approve")
            refute can_decide?(w, "agent:minutes", "building-solutions", "retire")
          end
        end

        defp level(w, actor, area) do
          {:ok, actor} = w.access.resolve(w.scope, actor)
          w.access.level(w.scope, actor, area)
        end

        defp can_see?(w, actor, area, visibility) do
          actor =
            case w.access.resolve(w.scope, actor) do
              {:ok, actor} -> actor
              {:error, :unknown_actor} -> %{id: actor, kind: :person, roles: []}
            end

          w.access.can_see?(w.scope, actor, %{area: area, context: [], visibility: visibility})
        end

        defp can_decide?(w, actor, area, action) do
          {:ok, actor} = w.access.resolve(w.scope, actor)
          w.access.can_decide?(w.scope, actor, area, action)
        end

        defp door?(w, actor, area) do
          {:ok, actor} = w.access.resolve(w.scope, actor)
          w.access.door?(w.scope, actor, area)
        end
      end
    ]
  end
end
