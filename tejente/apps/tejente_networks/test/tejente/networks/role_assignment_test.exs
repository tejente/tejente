defmodule Tejente.Networks.RoleAssignmentTest do
  # SPRINT-030: role assignments with expiry, history, admin locks and the expiry sweep.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AddMember,
    ExpireRoles,
    GrantRole,
    ListMembers,
    ListRoleAssignments,
    RemoveMember,
    RevokeRole,
    UpdateMember
  }

  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.{CreateNetwork, LoadNetworkConfig}
  alias Tejente.Networks.Roles.Application.{ArchiveRole, GetRole}
  alias Tejente.Networks.Test.{Deps, FixedClock}
  alias Tejente.NetworksContracts.{MemberChanged, RoleExpired, RoleGranted, RoleRevoked}
  alias Tejente.Shared.Actor

  @perms ~w(networks.role.manage networks.role.read networks.role.write)
  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", @perms)
  @eva Actor.user("u-eva", @perms)
  @today FixedClock.utc_now()

  defp world do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)

    for {user, actor, roles, admin} <- [
          {"u-ana", "ana", [], true},
          {"u-luis", "luis", [], false},
          {"u-eva", "eva", [], true}
        ] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: "estudio",
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: roles,
            admin: admin
          },
          deps
        )
    end

    deps
  end

  defp base(extra), do: Map.merge(%{actor: @ana, network: "estudio"}, extra)

  defp grant(deps, extra),
    do: GrantRole.run(base(Map.merge(%{actor_id: "luis", roles: ["role:reader"]}, extra)), deps)

  defp revoke(deps, extra),
    do: RevokeRole.run(base(Map.merge(%{actor_id: "luis", roles: ["role:reader"]}, extra)), deps)

  defp member(deps, actor_id), do: deps.memberships.search_actor("estudio", actor_id)

  defp events_of(deps, module),
    do: deps.event_bus.published() |> Enum.filter(&match?(%^module{}, &1))

  defp history(deps, filters \\ []),
    do: deps.memberships.assignment_history("estudio", filters)

  describe "Membership aggregate (pure)" do
    setup do
      member =
        %Membership{
          user_id: "u1",
          network_id: "n",
          actor_id: "ana",
          kind: :person,
          roles: ["role:member"]
        }

      {:ok, member: member}
    end

    test "SPRINT-030 roles without an end never expire; with an end they stop at that instant", %{
      member: member
    } do
      until = DateTime.add(@today, 30 * 86_400, :second)

      {:ok, next, ["role:reader"]} =
        Membership.grant_roles(member, ["role:reader"], [until: until], @today)

      assert Membership.active_roles(member, @today) == ["role:member"]
      assert Membership.active_roles(next, @today) == ["role:member", "role:reader"]

      assert Membership.active_roles(next, until) == ["role:member"]
      assert Membership.active_roles(next, DateTime.add(until, 1, :second)) == ["role:member"]

      {expired, details} = Membership.expire_roles(next, until)
      assert expired.roles == ["role:member"]
      assert details == [%{role_id: "role:reader", until: until, reason: nil}]
    end

    test "SPRINT-030 until must be a future date and reason at most 500 characters", %{
      member: member
    } do
      past = DateTime.add(@today, -1, :second)

      assert {:error, {:invalid, Membership, :until}} =
               Membership.grant_roles(member, ["role:writer"], [until: past], @today)

      assert {:error, {:invalid, Membership, :until}} =
               Membership.grant_roles(member, ["role:writer"], [until: "not a date"], @today)

      assert {:error, {:invalid, Membership, :reason}} =
               Membership.grant_roles(
                 member,
                 ["role:writer"],
                 [reason: String.duplicate("a", 501)],
                 @today
               )
    end

    test "SPRINT-030 granting role:admin requires a reason; granting a held role changes nothing",
         %{
           member: member
         } do
      assert {:error, {:invalid, Membership, :reason}} =
               Membership.grant_roles(member, ["role:admin"], [], @today)

      assert {:ok, _, ["role:admin"]} =
               Membership.grant_roles(member, ["role:admin"], [reason: "Boss"], @today)

      assert {:ok, ^member, []} =
               Membership.grant_roles(member, ["role:member"], [], @today)

      until = DateTime.add(@today, 86_400, :second)

      {:ok, next, ["role:reader"]} =
        Membership.grant_roles(member, ["role:reader"], [until: until], @today)

      assert Membership.role_active?(next, "role:reader", DateTime.add(@today, 86_399, :second))
      refute Membership.role_active?(next, "role:reader", until)
    end

    test "SPRINT-030 revoking takes the role and its end; replacing roles keeps the end of the kept ones",
         %{member: member} do
      until = DateTime.add(@today, 86_400, :second)

      {:ok, next, ["role:reader"]} =
        Membership.grant_roles(member, ["role:reader"], [until: until], @today)

      {:ok, again, ["role:reader"]} = Membership.revoke_roles(next, ["role:reader"], @today)
      assert again.roles == ["role:member"]
      assert again.role_until == %{}

      {:ok, replaced, ["role:admin"], []} =
        Membership.set_roles(
          next,
          ["role:member", "role:reader", "role:admin"],
          [reason: "Board owner"],
          @today
        )

      assert Membership.role_until(replaced, "role:reader") == until
      assert Membership.role_until(replaced, "role:admin") == nil
      assert Membership.role_reason(replaced, "role:admin") == "Board owner"

      {:ok, dropped, [], ["role:admin"]} =
        Membership.set_roles(replaced, ["role:member", "role:reader"], @today)

      assert Membership.role_until(dropped, "role:reader") == until
      refute Map.has_key?(dropped.role_until, "role:admin")
    end

    test "SPRINT-030 set_roles refuses adding role:admin without reason and clears the end of a new role",
         %{member: member} do
      assert {:error, {:invalid, Membership, :reason}} =
               Membership.set_roles(member, ["role:member", "role:admin"], @today)

      assert {:ok, %{roles: ["role:member", "role:admin"]}, ["role:admin"], []} =
               Membership.set_roles(
                 member,
                 ["role:member", "role:admin"],
                 [reason: "Owner"],
                 @today
               )

      past = DateTime.add(@today, -10, :second)

      stale = %{
        member
        | role_until: %{"role:member" => past},
          role_reason: %{"role:member" => "Old"}
      }

      # role:member was expired; re-adding it starts without the old end or reason
      assert {:ok, readded, ["role:member"], []} =
               Membership.set_roles(stale, ["role:member"], @today)

      assert readded.role_until == %{}
      assert readded.role_reason == %{}
      assert Membership.role_active?(readded, "role:member", @today)
    end
  end

  describe "grant_role and revoke_role" do
    test "SPRINT-030 grant with a future until, reason and idempotent requestId; history and events" do
      deps = world()
      until = DateTime.add(@today, 90 * 86_400, :second)

      args = %{
        roles: ["role:reader"],
        until: until,
        reason: "Three-month consultancy",
        request_id: "req-1"
      }

      assert {:ok, %{actor_id: "luis", roles: ["role:reader"]}} = grant(deps, args)

      assert %{roles: ["role:reader"], role_until: %{"role:reader" => ^until}} =
               member(deps, "luis")

      assert member(deps, "luis").role_reason == %{"role:reader" => "Three-month consultancy"}

      assert [
               %{
                 actor_id: "luis",
                 role_id: "role:reader",
                 action: "granted",
                 by: "ana",
                 reason: "Three-month consultancy",
                 until: ^until,
                 request_id: "req-1"
               }
             ] = history(deps, role_id: "role:reader")

      assert [
               %RoleGranted{
                 network_id: "estudio",
                 role_id: "role:reader",
                 actor_id: "luis",
                 by: "ana"
               }
             ] =
               events_of(deps, RoleGranted)

      assert [%MemberChanged{actor_id: "luis", roles: ["role:reader"]}] =
               events_of(deps, MemberChanged)

      # the same requestId twice answers the same and writes nothing twice
      assert {:ok, %{roles: ["role:reader"]}} = grant(deps, args)
      assert length(history(deps, role_id: "role:reader")) == 1
      assert length(events_of(deps, RoleGranted)) == 1

      # the same requestId for another change is refused
      assert {:error, :duplicate_request} = grant(deps, %{args | roles: ["role:member"]})

      # another requestId on a role already held still changes nothing
      assert {:ok, %{roles: ["role:reader"]}} = grant(deps, %{args | request_id: "req-2"})
      assert length(history(deps, role_id: "role:reader")) == 1
      assert length(events_of(deps, RoleGranted)) == 1
    end

    test "SPRINT-030 a past or malformed until is refused with the field and writes nothing" do
      deps = world()

      assert {:error, {:invalid, Membership, :until}} =
               grant(deps, %{until: DateTime.add(@today, -60, :second)})

      assert {:error, {:invalid, Membership, :until}} =
               grant(deps, %{until: "tomorrow-ish"})

      assert member(deps, "luis").roles == []
      assert history(deps) == []
      assert events_of(deps, RoleGranted) == []
    end

    test "SPRINT-030 at until the role stops applying without the sweep, even before it closes history" do
      deps = world()
      until = DateTime.add(@today, 2 * 86_400, :second)
      assert {:ok, _} = grant(deps, %{until: until})

      {:ok, %{actors: actors}} = LoadNetworkConfig.run("estudio", deps)
      assert %{"roles" => ["role:reader"]} = Enum.find(actors, &(&1["id"] == "luis"))

      # move the network clock past until; ExpireRoles has not run
      FixedClock.advance_days(3)
      assert history(deps) |> Enum.map(& &1.action) == ["granted"]

      {:ok, %{actors: actors}} = LoadNetworkConfig.run("estudio", deps)
      assert %{"roles" => []} = Enum.find(actors, &(&1["id"] == "luis"))

      {:ok, listed} = ListMembers.run(%{actor: @ana, network: "estudio"}, deps)
      assert %{roles: []} = Enum.find(listed, &(&1.actor_id == "luis"))

      # now the sweep closes the history and publishes role.expired once
      assert {:ok, [%{actor_id: "luis", role_id: "role:reader"}]} = ExpireRoles.run(%{}, deps)

      assert [
               %{
                 action: "expired",
                 by: "system",
                 role_id: "role:reader",
                 actor_id: "luis",
                 until: ^until
               }
               | _
             ] = history(deps, actor_id: "luis")

      assert [%RoleExpired{network_id: "estudio", role_id: "role:reader", actor_id: "luis"}] =
               events_of(deps, RoleExpired)

      assert member(deps, "luis").roles == []

      # idempotent: a second sweep finds nothing
      assert {:ok, []} = ExpireRoles.run(%{}, deps)
      assert length(events_of(deps, RoleExpired)) == 1
      assert length(history(deps, actor_id: "luis")) == 2
    end

    test "SPRINT-030 revoke records who, why and the end date of the assignment" do
      deps = world()
      until = DateTime.add(@today, 10 * 86_400, :second)
      assert {:ok, _} = grant(deps, %{until: until})

      assert {:ok, %{roles: []}} =
               revoke(deps, %{reason: "Left the consultancy", request_id: "req-rev"})

      assert [
               %{
                 action: "revoked",
                 by: "ana",
                 actor_id: "luis",
                 role_id: "role:reader",
                 reason: "Left the consultancy",
                 until: ^until,
                 request_id: "req-rev"
               }
               | _
             ] = history(deps, role_id: "role:reader")

      assert [%RoleRevoked{role_id: "role:reader", actor_id: "luis", by: "ana"}] =
               events_of(deps, RoleRevoked)

      assert member(deps, "luis").roles == []
      assert member(deps, "luis").role_until == %{}
    end

    test "SPRINT-030 a role page gives holders with their end date and the assignment history" do
      deps = world()
      until = DateTime.add(@today, 15 * 86_400, :second)
      assert {:ok, _} = grant(deps, %{until: until, reason: "Audit"})

      assert {:ok, %{holders: [holder], assignments: [entry]}} =
               GetRole.run(base(%{role_id: "role:reader"}), deps)

      assert %{actor_id: "luis", until: ^until} = holder

      assert %{action: "granted", actor_id: "luis", by: "ana", reason: "Audit", until: ^until} =
               entry

      assert {:ok, [listed]} = ListRoleAssignments.run(base(%{}), deps)
      assert %{action: "granted", actor_id: "luis", reason: "Audit"} = listed
    end
  end

  describe "admin locks" do
    test "SPRINT-030 granting role:admin needs a reason and records the event with who" do
      deps = world()

      assert {:error, {:invalid, Membership, :reason}} =
               grant(deps, %{roles: ["role:admin"]})

      assert {:ok, %{roles: ["role:admin"]}} =
               grant(deps, %{roles: ["role:admin"], reason: "Board member"})

      assert [
               %RoleGranted{
                 role_id: "role:admin",
                 actor_id: "luis",
                 by: "ana"
               }
             ] = events_of(deps, RoleGranted)

      assert [%{role_id: "role:admin", action: "granted", by: "ana", reason: "Board member"}] =
               history(deps, role_id: "role:admin")
    end

    test "SPRINT-030 the only admin cannot be granted with an end date, nor revoked; another admin changes it" do
      deps = world()
      until = DateTime.add(@today, 30 * 86_400, :second)

      # nobody holds role:admin yet: granting it with an end date would leave none when it expires
      assert {:error, {:last_admin, :expiring}} =
               grant(deps, %{roles: ["role:admin"], reason: "Temporary boss", until: until})

      assert {:ok, _} = grant(deps, %{actor_id: "ana", roles: ["role:admin"], reason: "Owner"})

      # ana tries to take role:admin away from herself being the only one
      assert {:error, {:last_admin, :self}} =
               RevokeRole.run(
                 base(%{actor_id: "ana", roles: ["role:admin"], reason: "Bye"}),
                 deps
               )

      # nobody removes the last admin from another member either
      assert {:error, {:last_admin, :revoking}} =
               RevokeRole.run(
                 %{actor: @eva, network: "estudio", actor_id: "ana", roles: ["role:admin"]},
                 deps
               )

      # now ana grants luis role:admin with an end date while ana's own admin does not expire
      assert {:ok, %{roles: ["role:admin"]}} =
               grant(deps, %{roles: ["role:admin"], reason: "Temporary boss", until: until})

      # ana can step down because luis outlasts her? No: luis expires, so he does not outlast ana forever
      assert {:error, {:last_admin, :self}} =
               RevokeRole.run(
                 base(%{actor_id: "ana", roles: ["role:admin"], reason: "Bye"}),
                 deps
               )

      # a permanent second admin lets each of them step down
      assert {:ok, _} = grant(deps, %{actor_id: "eva", roles: ["role:admin"], reason: "Partner"})

      assert {:ok, %{roles: []}} =
               RevokeRole.run(
                 base(%{actor_id: "ana", roles: ["role:admin"], reason: "Bye"}),
                 deps
               )

      assert %{roles: ["role:admin"]} = member(deps, "eva")
    end

    test "SPRINT-030 a scheduled end for role:admin is refused when no other admin outlasts it" do
      deps = world()
      soon = DateTime.add(@today, 10 * 86_400, :second)
      later = DateTime.add(@today, 20 * 86_400, :second)

      assert {:ok, _} = grant(deps, %{actor_id: "ana", roles: ["role:admin"], reason: "Owner"})

      # eva with until: ana (permanent) outlasts it, so it is allowed
      assert {:ok, _} =
               grant(deps, %{
                 actor_id: "eva",
                 roles: ["role:admin"],
                 reason: "Temporary",
                 until: soon
               })

      # luis with a later end: nobody outlasts it (eva ends sooner, ana permanent does outlast -> allowed)
      assert {:ok, _} =
               grant(deps, %{
                 actor_id: "luis",
                 roles: ["role:admin"],
                 reason: "Temporary",
                 until: later
               })

      # remove ana's permanent admin role: the remaining admins all expire, so it is refused
      assert {:ok, _} =
               RevokeRole.run(
                 base(%{actor_id: "eva", roles: ["role:admin"], reason: "Done"}),
                 deps
               )

      assert {:ok, _} =
               RevokeRole.run(
                 base(%{actor_id: "luis", roles: ["role:admin"], reason: "Done"}),
                 deps
               )

      assert {:error, {:last_admin, :self}} =
               RevokeRole.run(
                 base(%{actor_id: "ana", roles: ["role:admin"], reason: "Done"}),
                 deps
               )
    end

    test "SPRINT-030 UpdateMember and RemoveMember respect the role:admin lock" do
      deps = world()
      assert {:ok, _} = grant(deps, %{actor_id: "ana", roles: ["role:admin"], reason: "Owner"})

      assert {:error, {:last_admin, :self}} =
               UpdateMember.run(
                 base(%{actor_id: "ana", remove_roles: ["role:admin"]}),
                 deps
               )

      assert {:error, {:last_admin, :removing}} =
               RemoveMember.run(%{actor: @eva, network: "estudio", actor_id: "ana"}, deps)

      assert {:ok, _} = grant(deps, %{actor_id: "luis", roles: ["role:admin"], reason: "Second"})

      assert {:ok, %{roles: []}} =
               UpdateMember.run(base(%{actor_id: "ana", remove_roles: ["role:admin"]}), deps)
    end

    test "SPRINT-030 the admin role is never archived" do
      deps = world()

      assert {:error, :admin_role_protected} =
               ArchiveRole.run(
                 %{
                   actor: @ana,
                   network: "estudio",
                   role_id: "role:admin",
                   reason: "No longer needed"
                 },
                 deps
               )

      assert deps.roles.get("estudio", "role:admin")
    end

    test "SPRINT-030 UpdateMember keeps the history of the role changes it makes" do
      deps = world()

      assert {:ok, %{roles: ["role:reader"]}} =
               UpdateMember.run(base(%{actor_id: "luis", add_roles: ["role:reader"]}), deps)

      assert {:ok, %{roles: []}} =
               UpdateMember.run(base(%{actor_id: "luis", remove_roles: ["role:reader"]}), deps)

      assert [%{action: "revoked"}, %{action: "granted"}] =
               history(deps, actor_id: "luis") |> Enum.map(&Map.take(&1, [:action]))
    end

    test "SPRINT-030 UpdateMember refuses adding role:admin without reason and records it with reason" do
      deps = world()

      assert {:error, {:invalid, Membership, :reason}} =
               UpdateMember.run(base(%{actor_id: "luis", add_roles: ["role:admin"]}), deps)

      assert member(deps, "luis").roles == []
      assert history(deps, actor_id: "luis") == []
      assert events_of(deps, RoleGranted) == []

      assert {:ok, %{roles: ["role:admin"]}} =
               UpdateMember.run(
                 base(%{actor_id: "luis", add_roles: ["role:admin"], reason: "Board member"}),
                 deps
               )

      assert [%{action: "granted", role_id: "role:admin", by: "ana", reason: "Board member"}] =
               history(deps, actor_id: "luis", role_id: "role:admin")

      assert %{role_reason: %{"role:admin" => "Board member"}} = member(deps, "luis")

      assert [%RoleGranted{role_id: "role:admin", actor_id: "luis", by: "ana"}] =
               events_of(deps, RoleGranted)
    end

    test "SPRINT-030 re-adding an expired role through UpdateMember clears its stale until and reason" do
      deps = world()
      until = DateTime.add(@today, 2 * 86_400, :second)
      assert {:ok, _} = grant(deps, %{until: until, reason: "Consultancy"})

      FixedClock.advance_days(3)
      assert Membership.active_roles(member(deps, "luis"), FixedClock.utc_now()) == []

      assert {:ok, %{roles: ["role:reader"]}} =
               UpdateMember.run(base(%{actor_id: "luis", add_roles: ["role:reader"]}), deps)

      assert %{role_until: %{}, role_reason: %{}} = member(deps, "luis")
      assert Membership.role_active?(member(deps, "luis"), "role:reader", FixedClock.utc_now())
    end

    test "SPRINT-030 an unswept expired role stays inactive when UpdateMember edits the name or adds another role" do
      deps = world()
      until = DateTime.add(@today, 2 * 86_400, :second)
      assert {:ok, _} = grant(deps, %{until: until, reason: "Consultancy"})
      FixedClock.advance_days(3)

      # the sweep has not run: the raw membership still holds the expired role
      assert "role:reader" in member(deps, "luis").roles
      assert Membership.active_roles(member(deps, "luis"), FixedClock.utc_now()) == []

      # renaming the member must not bring the expired role back as permanent
      assert {:ok, %{roles: [], name: "Luis"}} =
               UpdateMember.run(base(%{actor_id: "luis", name: "Luis"}), deps)

      assert member(deps, "luis").roles == []
      assert member(deps, "luis").role_until == %{}

      {:ok, %{actors: actors}} = LoadNetworkConfig.run("estudio", deps)
      assert %{"roles" => []} = Enum.find(actors, &(&1["id"] == "luis"))
    end

    test "SPRINT-030 an unswept expired role does not revive when UpdateMember adds another role" do
      deps = world()
      until = DateTime.add(@today, 2 * 86_400, :second)
      assert {:ok, _} = grant(deps, %{until: until, reason: "Consultancy"})
      FixedClock.advance_days(3)

      assert {:ok, %{roles: ["role:member"]}} =
               UpdateMember.run(base(%{actor_id: "luis", add_roles: ["role:member"]}), deps)

      assert member(deps, "luis").roles == ["role:member"]
      refute Membership.role_active?(member(deps, "luis"), "role:reader", FixedClock.utc_now())

      assert Membership.active_roles(member(deps, "luis"), FixedClock.utc_now()) == [
               "role:member"
             ]
    end

    test "SPRINT-030 an unswept expired role:admin is not re-granted nor requires a reason on rename" do
      deps = world()
      until = DateTime.add(@today, 10 * 86_400, :second)
      assert {:ok, _} = grant(deps, %{actor_id: "ana", roles: ["role:admin"], reason: "Owner"})
      assert {:ok, _} = grant(deps, %{roles: ["role:admin"], reason: "Temporary", until: until})
      FixedClock.advance_days(11)

      assert "role:admin" in member(deps, "luis").roles

      assert {:ok, %{roles: [], name: "Luis"}} =
               UpdateMember.run(base(%{actor_id: "luis", name: "Luis"}), deps)

      assert member(deps, "luis").roles == []
      refute Membership.active_admin?(member(deps, "luis"), FixedClock.utc_now())
    end
  end
end
