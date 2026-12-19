defmodule TejenteWeb.MemberLiveTest do
  # AH3, AH4, MB2..MB5: the page of one member for the admin of the network (design EditarMiembro).
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.FindActorByApiKey
  alias Tejente.Accounts.Users.Application.RegisterUser
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers}

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository,
    as: Memberships

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    McpHelpers.seed_roles("estudio", ["role:site-manager", "role:lawyer"])
    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])
    %{conn: admin_conn, luis: luis_conn, luis_user: luis, admin: admin}
  end

  defp member(actor_id) do
    "estudio" |> Memberships.list() |> Enum.find(&(&1.actor_id == actor_id))
  end

  test "AH3 only the admin of the network opens a member page", %{luis: luis} do
    assert {:error, {:redirect, %{to: "/n/estudio", flash: %{"error" => _}}}} =
             live(luis, "/n/estudio/admin/members/ana")
  end

  test "AH3 the page shows the profile: name, read-only e-mail, fixed id, roles and agents",
       %{conn: conn, luis_user: luis} do
    {:ok, view, html} = live(conn, "/n/estudio/admin/members/luis")
    assert html =~ "luis"
    assert has_element?(view, "#member-email", luis.email)
    refute has_element?(view, ~s(input[name="member[email]"]))
    assert has_element?(view, "#member-id", "luis")
    refute has_element?(view, ~s(input[name="member[actor_id]"]))
    assert has_element?(view, "#member-agents", "0")
    assert has_element?(view, ~s(#back[href="/n/estudio/admin?tab=members"]))
    assert has_element?(view, ~s(#member-form input[name="member[name]"]))
  end

  test "AH3 the name, several catalog roles and the admin flag are saved together", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")

    html =
      view
      |> form("#member-form",
        member: %{
          name: "Luis Gil",
          roles: ["role:site-manager", "role:lawyer"],
          admin: "true"
        }
      )
      |> render_submit()

    assert html =~ "Cambios guardados"
    assert %{name: "Luis Gil", admin: true, roles: roles} = member("luis")
    assert Enum.sort(roles) == ["role:lawyer", "role:site-manager"]
    assert member("luis").actor_id == "luis"

    # the roles can also be taken away again
    view |> form("#member-form", member: %{roles: ["role:lawyer"]}) |> render_submit()
    assert member("luis").roles == ["role:lawyer"]
  end

  test "AH3 the page offers only roles of the catalog", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")
    assert has_element?(view, ~s(#member-form input[name="member[roles][]"][value="role:lawyer"]))
    refute has_element?(view, ~s(input[value="role:ghost"]))
  end

  test "AH3 a role outside the catalog is refused and nothing changes", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")

    html =
      render_hook(view, "save", %{
        "member" => %{"name" => "Otro", "roles" => ["role:ghost"], "admin" => "false"}
      })

    assert html =~ "role:ghost no está en el catálogo de roles"
    assert member("luis").roles == []
    assert member("luis").name != "Otro"
  end

  test "AH3 the network cannot be left without an admin", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/ana")

    assert view
           |> form("#member-form", member: %{admin: "false"})
           |> render_submit() =~ "no puede quedarse sin administradores"

    assert member("ana").admin
  end

  test "AH3 a taken name is explained", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")

    assert view |> form("#member-form", member: %{name: "ana"}) |> render_submit() =~
             "Otro miembro ya se llama así"
  end

  test "AH3 a role that owns an area says so, and that nobody else has it (RO8)", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/ana")
    assert has_element?(view, ~s([data-role="role:partner"]), "dueño de 1 área")
    assert has_element?(view, ~s([data-role="role:partner"]), "nadie más lo tiene")

    # taking it away is allowed: the area is warned about, not protected
    render_hook(view, "save", %{"member" => %{"roles" => [""], "admin" => "true"}})
    assert member("ana").roles == []
  end

  test "AH3 the password is reset from the page for a person, not for oneself", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")
    assert has_element?(view, ~s(#reset-luis[href="/n/estudio/members/luis/reset"]))

    {:ok, view, _} = live(conn, "/n/estudio/admin/members/ana")
    refute has_element?(view, "#reset-ana")
  end

  test "MB3 removing needs the name typed; the removed member is sent away at once and the name stays reserved",
       %{conn: conn, luis: luis} do
    {:ok, luis_view, _} = live(luis, "/n/estudio")
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")

    view |> element("#ask-remove") |> render_click()

    assert view |> form("#remove-form", remove: %{confirm: "otro"}) |> render_submit() =~
             "Escribe «luis» para confirmar"

    view |> form("#remove-form", remove: %{confirm: "luis"}) |> render_submit()
    assert_redirect(view, "/n/estudio/admin?tab=members")
    assert member("luis") == nil

    drain_all()
    assert_redirect(luis_view, "/networks")
    assert {:error, {:redirect, %{to: "/networks"}}} = live(luis, "/n/estudio")

    assert {:error, :actor_reserved} =
             Tejente.Networks.Memberships.Application.CreateInvitation.run(%{
               actor: Tejente.Shared.Actor.user(McpHelpers.user_id_of("estudio", "ana"), []),
               network: "estudio",
               email: "otra@estudio.es",
               actor_id: "luis",
               kind: :person,
               roles: [],
               admin: false
             })
  end

  test "MB9 removing from the page revokes the person's keys of this network only",
       %{conn: conn, luis_user: luis} do
    McpHelpers.create_network("otra", [])
    McpHelpers.add_member("otra", luis, "luis")

    [here, there] =
      for network <- ["estudio", "otra"] do
        build_conn()
        |> AuthHelpers.with_api_key_of(luis, ["knowledge.claim.read"], network)
        |> McpHelpers.token()
      end

    {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")
    view |> element("#ask-remove") |> render_click()
    view |> form("#remove-form", remove: %{confirm: "luis"}) |> render_submit()

    assert {:error, _} = FindActorByApiKey.run(%{token: here})
    assert {:ok, _} = FindActorByApiKey.run(%{token: there})
  end

  test "MB3 the last admin cannot be removed", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/members/ana")
    view |> element("#ask-remove") |> render_click()

    assert view |> form("#remove-form", remove: %{confirm: "ana"}) |> render_submit() =~
             "no puede quedarse sin administradores"

    assert member("ana")
  end

  test "AH3 a member of another network, or nobody, is not found here", %{conn: conn} do
    McpHelpers.create_network("otra", [])
    {_c, other} = log_in(build_conn())
    McpHelpers.add_member("otra", other, "intruso", [], true)

    for actor <- ["intruso", "nadie"] do
      assert {:error, {:live_redirect, %{to: "/n/estudio/admin?tab=members"}}} =
               live(conn, "/n/estudio/admin/members/#{actor}")
    end
  end

  test "WB17 a suspended network reads only", %{conn: conn} do
    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    {:ok, view, html} = live(conn, "/n/estudio/admin/members/luis")
    assert html =~ "suspendida"
    assert has_element?(view, ~s(#member-form button[type=submit][disabled]))
    assert has_element?(view, "#ask-remove[disabled]")
  end

  describe "member since (AH3)" do
    test "a person shows the day they joined; one from before the date was kept says so",
         %{conn: conn, luis_user: luis} do
      {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")
      assert has_element?(view, "#member-joined", "Hoy")

      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "UPDATE networks.memberships SET joined_at = NULL WHERE user_id = $1",
        [luis.id]
      )

      {:ok, view, _} = live(conn, "/n/estudio/admin/members/luis")
      assert has_element?(view, "#member-joined", "Sin fecha")
    end

    test "an agent member shows nothing", %{conn: conn} do
      {_c, user} = log_in(build_conn())

      :ok =
        Tejente.Networks.Memberships.Application.AddMember.run(%{
          actor: Tejente.Shared.Actor.system(),
          network: "estudio",
          user_id: user.id,
          actor_id: "bot",
          kind: :agent,
          roles: []
        })

      {:ok, view, _} = live(conn, "/n/estudio/admin/members/bot")
      refute has_element?(view, "#member-joined")
    end
  end

  describe "last access (AH4)" do
    test "the admin sees the last access, says it is to the whole installation, and a new account is 'never'",
         %{conn: conn} do
      {:ok, view, html} = live(conn, "/n/estudio/admin/members/luis")
      assert has_element?(view, "#member-last-login", "Hoy")
      assert html =~ "en toda la instalación"

      id = Ecto.UUID.generate()

      :ok =
        RegisterUser.run(%{id: id, email: "nunca@example.com", password: "correct horse battery"})

      McpHelpers.add_member("estudio", %{id: id}, "nuevo", [])

      {:ok, view, _} = live(conn, "/n/estudio/admin/members/nuevo")
      assert has_element?(view, "#member-last-login", "Nunca")
      assert has_element?(view, "#member-created")
    end

    test "a member who does not administer cannot see it, nor anyone else's page", %{luis: luis} do
      assert {:error, {:redirect, %{to: "/n/estudio"}}} =
               live(luis, "/n/estudio/admin/members/ana")

      {:ok, _view, html} = live(luis, "/n/estudio")
      refute html =~ "Último acceso"
    end

    test "it is not shown for someone who is only in another network", %{conn: conn} do
      McpHelpers.create_network("otra", [])
      {_c, other} = log_in(build_conn())
      McpHelpers.add_member("otra", other, "intruso", [], true)

      assert {:error, {:live_redirect, _}} = live(conn, "/n/estudio/admin/members/intruso")
    end
  end
end
