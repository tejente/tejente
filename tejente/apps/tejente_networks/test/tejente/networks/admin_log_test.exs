defmodule Tejente.Networks.AdminLogTest do
  # SPRINT-042: every administration action of `networks` leaves exactly one entry, and only the admin reads it.
  use ExUnit.Case, async: true

  alias Tejente.Networks.AdminLog.Application.ListAdminLog

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AddMember,
    CreateInvitation,
    ExpireRoles,
    GrantRole,
    RemoveMember,
    ResendInvitation,
    RevokeInvitation,
    RevokeRole,
    SetNetworkAdmin,
    UpdateMember
  }

  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Settings.Application.SharingSettings
  alias Tejente.Networks.Test.{Catalog, Deps, FixedClock}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", [])
  @luis Actor.user("u-luis", [])
  @otto Actor.user("u-otto", [])

  defp world do
    deps = Deps.networks()

    for id <- ~w(estudio otra),
        do: {:ok, _} = CreateNetwork.run(%{actor: @instance, id: id, name: id}, deps)

    for {network, user, actor, admin} <- [
          {"estudio", "u-ana", "ana", true},
          {"estudio", "u-luis", "luis", false},
          {"otra", "u-otto", "otto", true}
        ] do
      Catalog.seed(deps, network, ["role:reader", "role:writer"])

      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: network,
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: [],
            admin: admin
          },
          deps
        )
    end

    deps
  end

  defp base(extra), do: Map.merge(%{actor: @ana, network: "estudio"}, extra)

  defp entries(deps, filters \\ %{}) do
    {:ok, %{entries: entries}} = ListAdminLog.run(base(filters), deps)
    entries
  end

  # the entries `fun` added, newest first
  defp added(deps, fun) do
    before = entries(deps)
    fun.()
    entries(deps) -- before
  end

  defp one(deps, fun) do
    assert [entry] = added(deps, fun)
    assert %DateTime{} = entry.at
    entry
  end

  defp invite(deps, actor_id) do
    {:ok, result} =
      CreateInvitation.run(
        base(%{
          email: "#{actor_id}@example.com",
          actor_id: actor_id,
          kind: :person,
          roles: [],
          admin: false
        }),
        deps
      )

    result
  end

  test "ADM1 creating a member records who added whom, and the instance account is named by its name" do
    deps = world()

    assert [%{event: "member.added", by: "system", on: "luis"}, _ana] = entries(deps)
    refute inspect(entries(deps)) =~ "u-luis"

    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "nueva", name: "Nueva"}, deps)

    {:ok, _} =
      CreateInvitation.run(
        %{
          actor: @instance,
          network: "nueva",
          email: "mar@example.com",
          actor_id: "mar",
          kind: :person,
          roles: ["role:admin"],
          admin: true
        },
        deps
      )

    assert [%{event: "invitation.sent", by: "instance-admin", on: "mar"}] =
             deps.admin_log.list("nueva", %{limit: 10})
  end

  test "ADM1 invite, resend, revoke and accept each leave one entry without e-mail or token" do
    deps = world()
    invitation = one(deps, fn -> invite(deps, "eva") end)

    assert %{event: "invitation.sent", by: "ana", on: "eva", reason: nil} = invitation
    id = invitation.detail["invitationId"]

    assert %{event: "invitation.resent", by: "ana", on: "eva"} =
             one(deps, fn ->
               {:ok, _} = ResendInvitation.run(base(%{id: id}), deps)
             end)

    assert %{event: "invitation.revoked", by: "ana", on: "eva"} =
             one(deps, fn -> :ok = RevokeInvitation.run(base(%{id: id}), deps) end)

    %{token: token} = invite(deps, "nora")

    assert %{event: "member.added", by: "nora", on: "nora"} =
             one(deps, fn ->
               {:ok, _} = AcceptInvitation.run(%{user_id: "u-nora", token: token}, deps)
             end)

    refute inspect(entries(deps)) =~ "example.com"
    refute inspect(entries(deps)) =~ token
  end

  test "ADM1 update, settings, role assign and unassign and remove each leave one entry" do
    deps = world()

    assert %{event: "member.updated", by: "ana", on: "luis", reason: "promotion"} =
             entry =
             one(deps, fn ->
               {:ok, _} =
                 UpdateMember.run(
                   base(%{
                     actor_id: "luis",
                     roles: ["role:reader"],
                     name: "Luis P",
                     reason: "promotion"
                   }),
                   deps
                 )
             end)

    assert entry.detail == %{"rolesAdded" => ["role:reader"], "changed" => ["name", "roles"]}
    refute inspect(entry) =~ "Luis P"

    assert %{event: "settings.changed", by: "ana", on: nil, detail: %{"showMemberEmails" => true}} =
             one(deps, fn ->
               {:ok, _} = SharingSettings.run(base(%{show_member_emails: true}), deps)
             end)

    assert %{event: "role.assigned", on: "luis", detail: %{"roles" => ["role:writer"]}} =
             one(deps, fn ->
               {:ok, _} =
                 GrantRole.run(base(%{actor_id: "luis", roles: ["role:writer"]}), deps)
             end)

    assert %{event: "role.unassigned", on: "luis", reason: "done", detail: %{"roles" => roles}} =
             one(deps, fn ->
               {:ok, _} =
                 RevokeRole.run(
                   base(%{actor_id: "luis", roles: ["role:writer"], reason: "done"}),
                   deps
                 )
             end)

    assert roles == ["role:writer"]

    # the role screen assigns through UpdateMember
    assert %{event: "role.assigned", detail: %{"roles" => ["role:writer"]}} =
             one(deps, fn ->
               {:ok, _} =
                 UpdateMember.run(base(%{actor_id: "luis", add_roles: ["role:writer"]}), deps)
             end)

    assert %{event: "role.unassigned", detail: %{"roles" => ["role:writer"]}} =
             one(deps, fn ->
               {:ok, _} =
                 UpdateMember.run(base(%{actor_id: "luis", remove_roles: ["role:writer"]}), deps)
             end)

    assert %{event: "member.updated", detail: %{"admin" => true}} =
             one(deps, fn ->
               {:ok, _} = SetNetworkAdmin.run(base(%{actor_id: "luis", admin: true}), deps)
             end)

    assert %{event: "member.removed", by: "ana", on: "luis", reason: "left"} =
             one(deps, fn ->
               :ok = RemoveMember.run(base(%{actor_id: "luis", reason: " left "}), deps)
             end)
  end

  test "ADM1 an expiring role leaves one entry by the system" do
    deps = world()
    until = DateTime.add(FixedClock.utc_now(), 86_400)

    assert %{detail: %{"until" => iso}} =
             one(deps, fn ->
               {:ok, _} =
                 GrantRole.run(
                   base(%{actor_id: "luis", roles: ["role:reader"], until: until}),
                   deps
                 )
             end)

    assert {:ok, ^until, _} = DateTime.from_iso8601(iso)
    FixedClock.advance_days(2)

    assert %{event: "role.expired", by: "system", on: "luis", at: at} =
             one(deps, fn -> {:ok, [_]} = ExpireRoles.run(%{}, deps) end)

    assert DateTime.compare(at, until) == :eq

    assert added(deps, fn -> {:ok, []} = ExpireRoles.run(%{}, deps) end) == []
  end

  test "ADM2 a refused or repeated action adds nothing" do
    deps = world()
    %{invitation: invitation} = invite(deps, "eva")
    :ok = RevokeInvitation.run(base(%{id: invitation.id}), deps)

    grant = base(%{actor_id: "luis", roles: ["role:reader"], request_id: "r1"})
    {:ok, _} = GrantRole.run(grant, deps)
    {:ok, _} = SharingSettings.run(base(%{show_member_emails: true}), deps)

    assert added(deps, fn ->
             # repeated, idempotent
             {:ok, _} = GrantRole.run(grant, deps)
             {:ok, _} = GrantRole.run(Map.delete(grant, :request_id), deps)
             {:ok, _} = RevokeRole.run(base(%{actor_id: "luis", roles: ["role:writer"]}), deps)
             {:ok, _} = SharingSettings.run(base(%{show_member_emails: true}), deps)
             {:ok, _} = SharingSettings.run(base(%{}), deps)
             {:ok, _} = SetNetworkAdmin.run(base(%{actor_id: "luis", admin: false}), deps)

             {:ok, _} =
               UpdateMember.run(base(%{actor_id: "luis", roles: ["role:reader"]}), deps)

             {:ok, _} =
               UpdateMember.run(base(%{actor_id: "luis", add_roles: ["role:reader"]}), deps)

             # refused
             {:error, :not_pending} = RevokeInvitation.run(base(%{id: invitation.id}), deps)
             {:error, :last_admin} = RemoveMember.run(base(%{actor_id: "ana"}), deps)

             {:error, {:not_found, :member, "nadie"}} =
               RemoveMember.run(base(%{actor_id: "nadie"}), deps)

             {:error, _} = RemoveMember.run(base(%{actor: @luis, actor_id: "ana"}), deps)

             {:error, _} =
               AddMember.run(
                 %{
                   actor: Actor.system(),
                   network: "estudio",
                   user_id: "u-luis",
                   actor_id: "luis2",
                   kind: :person
                 },
                 deps
               )

             {:error, _} =
               RemoveMember.run(
                 base(%{actor_id: "luis", reason: String.duplicate("x", 501)}),
                 deps
               )
           end) == []
  end

  test "ADM3 only the admin of the network reads its log, never another network's" do
    deps = world()
    invite(deps, "eva")

    for actor <- [@luis, @otto, @instance] do
      assert {:error, {:forbidden, :network_admin}} =
               ListAdminLog.run(base(%{actor: actor}), deps)
    end

    {:ok, %{entries: other}} = ListAdminLog.run(%{actor: @otto, network: "otra"}, deps)
    assert Enum.map(other, & &1.on) == ["otto"]
  end

  test "PG1 PG2 the log takes up to 100 entries, 20 by default, and walks them all with their total" do
    deps = world()

    for n <- 1..101 do
      FixedClock.advance_days(1)
      {:ok, _} = SharingSettings.run(base(%{show_member_emails: rem(n, 2) == 1}), deps)
    end

    assert {:ok, %{entries: page, total: total}} = ListAdminLog.run(base(%{}), deps)
    assert length(page) == 20
    assert total == 103

    assert {:ok, %{entries: first, total: ^total, next_cursor: cursor}} =
             ListAdminLog.run(base(%{limit: 100}), deps)

    assert length(first) == 100

    assert {:ok, %{entries: rest, total: ^total} = last} =
             ListAdminLog.run(base(%{limit: 100, cursor: cursor}), deps)

    refute Map.has_key?(last, :next_cursor)
    assert length(Enum.uniq_by(first ++ rest, & &1.id)) == total

    # the total is of what matches the filters, in this network only
    assert {:ok, %{total: 101}} = ListAdminLog.run(base(%{event: "settings.changed"}), deps)

    for bad <- [0, 101] do
      assert {:error, {:invalid, ListAdminLog, :limit}} =
               ListAdminLog.run(base(%{limit: bad}), deps)
    end
  end

  test "ADM4 list filters by person, event and dates and pages at most 20" do
    deps = world()

    for n <- 1..22 do
      FixedClock.advance_days(1)
      {:ok, _} = SharingSettings.run(base(%{show_member_emails: rem(n, 2) == 1}), deps)
    end

    assert {:ok, %{entries: page, next_cursor: cursor}} = ListAdminLog.run(base(%{}), deps)
    assert length(page) == 20
    assert {:ok, %{entries: rest} = last} = ListAdminLog.run(base(%{cursor: cursor}), deps)
    refute Map.has_key?(last, :next_cursor)
    all = page ++ rest
    assert length(all) == 24
    assert Enum.map(all, & &1.at) == Enum.sort(Enum.map(all, & &1.at), {:desc, DateTime})
    assert length(Enum.uniq_by(all, & &1.id)) == 24

    # who did it or on whom
    assert [%{event: "member.added", on: "luis"}] = entries(deps, %{actor_id: "luis"})
    assert length(entries(deps, %{actor_id: "ana", limit: 3})) == 3
    assert Enum.all?(entries(deps, %{event: "member.added"}), &(&1.event == "member.added"))

    [_newest, second | _] = all
    iso = DateTime.to_iso8601(second.at)
    assert length(entries(deps, %{from: iso})) == 2
    assert [^second | _] = entries(deps, %{until: iso})

    for bad <- [%{event: "x"}, %{from: "ayer"}, %{cursor: "x"}, %{limit: 101}] do
      assert {:error, {:invalid, ListAdminLog, _}} = ListAdminLog.run(base(bad), deps)
    end
  end
end
