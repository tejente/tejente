defmodule TejenteWeb.AwaitingMembersLiveTest do
  # NI18-NI21 (SPRINT-182): those of an imported network who wait, on the members screen of its administrators.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Shared.Infrastructure.Repo, as: AccountsRepo
  alias Tejente.Networks.Memberships.Application.ListInvitations
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias TejenteWeb.Mail
  alias TejenteWeb.Test.McpHelpers

  @network "awaiting-screen"
  @path "/n/#{@network}/admin?tab=members"

  setup %{conn: conn} do
    previous = Application.get_env(:tejente_web, Mail)
    Application.delete_env(:tejente_web, Mail)
    on_exit(fn -> if previous, do: Application.put_env(:tejente_web, Mail, previous) end)

    McpHelpers.create_network(@network, [])
    McpHelpers.seed_roles(@network, ["role:site-manager"])
    {conn, admin} = log_in(conn)
    McpHelpers.add_member(@network, admin, "ana", [], true)

    waits("pepe", "José Pérez", "jose@example.com", roles: ["role:site-manager", "role:gone"])
    waits("luz", "Luz Rey", "luz@example.com", admin: true)

    %{conn: put_req_header(conn, "accept-language", "en"), admin: admin}
  end

  defp waits(actor_id, name, email, options \\ []) do
    Repo.insert_all(
      "awaiting_members",
      [
        %{
          network_id: @network,
          actor_id: actor_id,
          name: name,
          kind: "person",
          roles: options[:roles] || [],
          role_until: %{},
          role_reason: %{},
          admin: options[:admin] || false,
          email: email
        }
      ],
      prefix: "networks"
    )
  end

  defp invitations(admin) do
    {:ok, all} = ListInvitations.run(%{actor: admin.actor, network: @network})
    Enum.frequencies_by(all, &{&1.actor_id, &1.state})
  end

  # the mails are sent by a task of their own
  defp eventually(view, text, tries \\ 100) do
    html = render(view)

    cond do
      html =~ text ->
        html

      tries == 0 ->
        flunk("never shown: #{text}")

      true ->
        Process.sleep(20)
        eventually(view, text, tries - 1)
    end
  end

  defp row(actor_id), do: "#awaiting [data-awaiting=#{actor_id}]"

  test "NI18 who waits is listed with e-mail and roles, and who would administer is said", %{
    conn: conn
  } do
    {:ok, view, html} = live(conn, @path)
    assert has_element?(view, row("pepe"), "José Pérez")
    assert has_element?(view, row("pepe"), "jose@example.com")
    assert has_element?(view, row("pepe"), "No longer in the network: Gone")
    assert has_element?(view, row("luz"), "administers")
    assert html =~ "Luz Rey (luz@example.com) will administer the network or own its areas"
    assert has_element?(view, "#invite-awaiting-all[data-confirm*='Luz Rey (luz@example.com)']")
    assert has_element?(view, "button#invite-pepe")
    refute has_element?(view, "#invite-pepe[data-confirm]")
    assert has_element?(view, "#invite-luz[data-confirm]")
  end

  test "NI19 inviting one shows the link once when there is no mail", %{conn: conn, admin: admin} do
    {:ok, view, _} = live(conn, @path)
    html = view |> element("#invite-pepe") |> render_click()
    assert html =~ "Invitation link"
    assert html =~ "/invitations/"
    assert html =~ "the network no longer has them: Gone"
    refute has_element?(view, "#invite-pepe")
    assert has_element?(view, row("pepe"), "invited")
    assert invitations(admin) == %{{"pepe", :pending} => 1}

    {:ok, _, again} = live(conn, @path)
    refute again =~ "/invitations/"
  end

  test "NI19 inviting all, twice and from two windows, makes one invitation for each", %{
    conn: conn,
    admin: admin
  } do
    {:ok, view, _} = live(conn, @path)
    {:ok, other, _} = live(conn, @path)

    view |> element("#invite-awaiting-all") |> render_click()
    html = eventually(view, "Invitation link for luz@example.com")
    assert html =~ "Invitation link for jose@example.com"
    assert html =~ "2 invitations made."

    # the other window has not been told yet
    render_click(with_target(other, "#awaiting"), "invite_all", %{})
    render_click(with_target(view, "#awaiting"), "invite_all", %{})

    assert invitations(admin) == %{{"pepe", :pending} => 1, {"luz", :pending} => 1}
    refute has_element?(view, "#invite-awaiting-all")
  end

  test "NI19 an address that cannot be invited is said without saying why, and the rest goes on",
       %{
         conn: conn,
         admin: admin
       } do
    # the role is written straight: granting it would keep the lock of the account in the test's transaction
    root = create_user()

    AccountsRepo.query!("UPDATE accounts.users SET roles = $1 WHERE email = $2", [
      ["instance_admin"],
      root.email
    ])

    waits("root", "Root", root.email)
    {:ok, view, _} = live(conn, @path)

    view |> element("#invite-awaiting-all") |> render_click()
    assert has_element?(view, row("root"), "This address cannot be invited.")
    assert invitations(admin) == %{{"pepe", :pending} => 1, {"luz", :pending} => 1}
  end

  test "NI20 an e-mail is corrected, with its error on the field", %{conn: conn} do
    {:ok, view, _} = live(conn, @path)
    view |> element("#email-pepe") |> render_click()
    assert has_element?(view, "label[for=awaiting_email]")

    html = view |> form("#awaiting-email", %{"email" => "luz@example.com"}) |> render_submit()
    assert html =~ "Another person who waits has that e-mail."
    assert has_element?(view, "#awaiting_email[aria-invalid=true]")

    view |> form("#awaiting-email", %{"email" => "jp@example.com"}) |> render_submit()
    assert has_element?(view, row("pepe"), "jp@example.com")
    refute has_element?(view, "#awaiting-email")
  end

  test "NI20 who is discarded leaves the list", %{conn: conn} do
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#discard-pepe[data-confirm]")
    view |> element("#discard-pepe") |> render_click()
    refute has_element?(view, row("pepe"))
    assert has_element?(view, row("luz"))
  end

  test "NI18 an administrator demoted with the page open does nothing more", %{
    conn: conn,
    admin: admin
  } do
    {:ok, view, _} = live(conn, @path)

    Repo.query!("UPDATE networks.memberships SET admin = false WHERE network_id = $1", [@network])

    result = view |> element("#invite-pepe") |> render_click()
    assert {:error, {:live_redirect, %{to: "/n/" <> @network}}} = result
    Repo.query!("UPDATE networks.memberships SET admin = true WHERE network_id = $1", [@network])
    assert invitations(admin) == %{}
  end

  test "NI18 who would own every area is warned of and confirmed, without being an administrator",
       %{conn: conn} do
    McpHelpers.seed_roles(@network, ["role:admin"])
    waits("sol", "Sol Paz", "sol@example.com", roles: ["role:admin"])
    {:ok, view, _} = live(conn, @path)

    assert has_element?(view, "#awaiting-admins", "Sol Paz (sol@example.com)")
    assert has_element?(view, "#invite-sol[data-confirm*='Sol Paz (sol@example.com)']")
  end

  test "NI19 an e-mail changed in another window invites nobody from the old one", %{
    conn: conn,
    admin: admin
  } do
    {:ok, stale, _} = live(conn, @path)
    {:ok, view, _} = live(conn, @path)
    view |> element("#email-pepe") |> render_click()
    view |> form("#awaiting-email", %{"email" => "jp@example.com"}) |> render_submit()

    html = stale |> element("#invite-pepe") |> render_click()
    assert html =~ "e-mail changed since this page"
    assert invitations(admin) == %{}
    # and now it shows the new one
    assert has_element?(stale, row("pepe"), "jp@example.com")
  end

  test "NI20 the e-mail of somebody who is a member is refused in the form", %{
    conn: conn,
    admin: admin
  } do
    {:ok, view, _} = live(conn, @path)
    view |> element("#email-pepe") |> render_click()
    html = view |> form("#awaiting-email", %{"email" => admin.email}) |> render_submit()

    assert html =~ "already a member of this network"
    refute html =~ "E-mail changed."
    assert has_element?(view, "#awaiting_email[aria-invalid=true]")
  end

  test "NI19 the focus goes where the answer is, and the regions that speak are always there", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#awaiting-messages[aria-live=polite]")
    assert has_element?(view, "#awaiting-links[aria-live=polite]")

    view |> element("#email-pepe") |> render_click()
    view |> form("#awaiting-email", %{"email" => "nonsense"}) |> render_submit()
    assert_push_event(view, "focus", %{id: "awaiting_email"})

    view |> element("#awaiting-email button", "Cancel") |> render_click()
    assert_push_event(view, "focus", %{id: "email-pepe"})

    view |> element("#email-pepe") |> render_click()
    view |> form("#awaiting-email", %{"email" => "jp@example.com"}) |> render_submit()
    assert_push_event(view, "focus", %{id: "email-pepe"})

    view |> element("#invite-pepe") |> render_click()
    assert_push_event(view, "focus", %{id: "awaiting-sent-pepe"})
    assert has_element?(view, "#awaiting-sent-pepe[tabindex='-1']")
  end

  test "NI18 on a phone each person is a card, with the actions under them", %{conn: conn} do
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "table.cj-stacked td[data-label='Status']")
  end

  test "NI18 with many who would govern, a few are named, the rest counted and each marked", %{
    conn: conn
  } do
    for n <- 1..7, do: waits("gob#{n}", "Gob #{n}", "gob#{n}@example.com", admin: true)
    {:ok, view, _} = live(conn, @path)

    assert has_element?(view, "#awaiting-admins", "and 3 more")
    assert has_element?(view, "#invite-awaiting-all[data-confirm*='and 3 more']")
    refute has_element?(view, "#awaiting-admins", "gob7@example.com")

    for actor_id <- ["luz" | for(n <- 1..7, do: "gob#{n}")] do
      assert has_element?(view, row(actor_id) <> " td[data-label=Administration]", "administers")
    end

    refute has_element?(view, row("pepe") <> " td[data-label=Administration]", "administers")
  end

  test "NI18 who owns areas without the flag is marked in its row", %{conn: conn} do
    McpHelpers.seed_roles(@network, ["role:admin"])
    waits("sol", "Sol Paz", "sol@example.com", roles: ["role:admin"])
    {:ok, view, _} = live(conn, @path)
    cell = " td[data-label=Administration]"
    assert has_element?(view, row("sol") <> cell, "governs areas")
    refute has_element?(view, row("pepe") <> cell, "governs areas")
  end

  test "NI19 a refusal takes the focus to its row, and discarding to the next one", %{conn: conn} do
    # the role is written straight: granting it would keep the lock of the account in the test's transaction
    root = create_user()

    AccountsRepo.query!("UPDATE accounts.users SET roles = $1 WHERE email = $2", [
      ["instance_admin"],
      root.email
    ])

    waits("root", "Root", root.email)
    {:ok, view, _} = live(conn, @path)

    view |> element("#invite-root") |> render_click()
    assert_push_event(view, "focus", %{id: "awaiting-note-root"})
    assert has_element?(view, "#awaiting-note-root[tabindex='-1']", "cannot be invited")

    order =
      render(view) |> then(&Regex.scan(~r/data-awaiting="([^"]+)"/, &1)) |> Enum.map(&List.last/1)

    [first, second, third] = order
    view |> element("#discard-#{second}") |> render_click()
    assert_push_event(view, "focus", %{id: id})
    assert id == "email-#{third}"

    view |> element("#discard-#{third}") |> render_click()
    assert_push_event(view, "focus", %{id: id})
    assert id == "email-#{first}"

    view |> element("#discard-#{first}") |> render_click()
    assert_push_event(view, "focus", %{id: "awaiting-messages"})
  end
end
