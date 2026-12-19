defmodule TejenteWeb.AdminLogWebTest do
  # SPRINT-042, ADM1: what the admin does in the screens leaves the same entries as over MCP.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Networks.AdminLog.Application.ListAdminLog
  alias TejenteWeb.Mail
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    McpHelpers.seed_roles("estudio", ["role:site-manager"])
    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)
    {_, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])

    previous = Application.get_env(:tejente_web, Mail)
    Application.delete_env(:tejente_web, Mail)

    on_exit(fn ->
      if previous, do: Application.put_env(:tejente_web, Mail, previous)
    end)

    %{conn: admin_conn, admin: admin, luis: luis}
  end

  defp entries(admin) do
    drain_all()

    {:ok, %{entries: entries}} =
      ListAdminLog.run(%{actor: admin.actor, network: "estudio"})

    Enum.reverse(entries)
  end

  # the entries `fun` adds, oldest first, as {event, by, on}
  defp added(ctx, fun) do
    before = entries(ctx.admin)
    fun.()
    for e <- entries(ctx.admin) -- before, do: {e.event, e.by, e.on}
  end

  test "ADM1 invite, resend, revoke and settings from the members screen", %{conn: conn} = ctx do
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")

    assert [{"invitation.sent", "ana", "nuria"}] =
             added(ctx, fn ->
               if has_element?(view, "#show-invite"),
                 do: view |> element("#show-invite") |> render_click()

               view
               |> form("#invite-form",
                 invite: %{
                   email: "nuria@estudio.es",
                   actor_id: "nuria",
                   kind: "person",
                   roles: "role:site-manager",
                   admin: "false"
                 }
               )
               |> render_submit()
             end)

    [_, id] =
      Regex.run(~r/data-invitation="([^"]+)"/, render(element(view, "[data-invitation]")))

    assert [{"invitation.resent", "ana", "nuria"}] =
             added(ctx, fn -> view |> element("#resend-#{id}") |> render_click() end)

    assert [{"invitation.revoked", "ana", "nuria"}] =
             added(ctx, fn -> view |> element("#revoke-#{id}") |> render_click() end)

    assert [{"settings.changed", "ana", nil}] =
             added(ctx, fn ->
               view
               |> form("#sharing-form", sharing: %{show_member_emails: "true"})
               |> render_submit()
             end)
  end

  test "ADM1 account, edit, role screen, reset, agent and removal from the screens",
       %{conn: conn, luis: luis} = ctx do
    {:ok, view, _} = live(conn, "/n/estudio/members/new-account")

    assert [{"member.added", "ana", "pablo"}] =
             added(ctx, fn ->
               view
               |> form("#account-form",
                 account: %{
                   email: "pablo@estudio.es",
                   actor_id: "pablo",
                   roles: "role:site-manager",
                   admin: "false"
                 }
               )
               |> render_submit()
             end)

    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")

    assert [{"member.updated", "ana", "luis"}] =
             added(ctx, fn ->
               view |> form("#member-form", member: %{name: "Luis P"}) |> render_submit()
             end)

    {:ok, view, _} = live(conn, "/n/estudio/roles/site-manager")

    assert [{"role.assigned", "ana", "luis"}] =
             added(ctx, fn ->
               view |> form("#holder-form", holder: %{actor: "luis"}) |> render_submit()
             end)

    assert [{"role.unassigned", "ana", "luis"}] =
             added(ctx, fn -> view |> element("#remove-holder-luis") |> render_click() end)

    {:ok, view, _} = live(conn, "/n/estudio/members/luis/reset")

    assert [{"password.reset", "ana", "luis"}] =
             added(ctx, fn ->
               view |> form("#reset-form", reset: %{agents: "false"}) |> render_submit()
             end)

    keys =
      for name <- ["uno", "dos"] do
        {:ok, created} =
          CreateApiKey.run(%{
            id: Ecto.UUID.generate(),
            name: name,
            permissions: ["knowledge.claim.read"],
            network: "estudio",
            full: false,
            actor: luis.actor
          })

        created.id
      end

    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=agents")

    assert [{"agent.revoked", "ana", "luis"}] =
             added(ctx, fn ->
               view
               |> with_target("#agents")
               |> render_click("revoke", %{"kind" => "key", "id" => hd(keys)})
             end)

    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")
    view |> element("#ask-remove") |> render_click()

    removed =
      added(ctx, fn ->
        view |> form("#remove-form", remove: %{confirm: "luis"}) |> render_submit()
      end)

    assert Enum.sort(removed) == [
             {"agent.revoked", "ana", "luis"},
             {"member.removed", "ana", "luis"}
           ]
  end

  test "ADM1 a reset by the instance admin, without a membership, names who was reset", ctx do
    {conn, _} = log_in(build_conn(), ["instance_admin"])
    {:ok, view, _} = live(conn, "/admin/networks/estudio/members/luis/reset")

    assert [{"password.reset", "instance-admin", "luis"}] =
             added(ctx, fn ->
               view |> form("#reset-form", reset: %{agents: "false"}) |> render_submit()
             end)
  end
end
