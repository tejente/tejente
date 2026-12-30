defmodule TejenteWeb.FormsLiveTest do
  # FM27-FM34 (SPRINT-166): the page to fill in a form and the forms page, in a network this test creates.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Accounts.Users.Application.CreateTemporaryUser

  alias Tejente.Knowledge.Forms.Application.{
    Create,
    Publish,
    Submissions,
    Submit,
    Update
  }

  alias Tejente.Knowledge.Forms.Application.{Archive, Pause}
  alias Tejente.Networks.Memberships.Application.{RemoveMember, RevokeRole}
  alias Tejente.Networks.Roles.Application.UpdateRole
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @network "formsweb"
  # `payroll` is read by partners only; `front` by everybody
  @areas [
    %{
      "id" => "payroll",
      "owner" => "role:partner",
      "policy" => %{
        "level" => "open",
        "defaultVisibility" => "role:partner",
        "forbiddenData" => ["national_id"]
      }
    },
    %{"id" => "front", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{"id" => "store", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{"id" => "shop", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    # an employee gets a read cell there in one test: they see it and write nothing
    %{
      "id" => "rules",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    },
    %{
      "id" => "vault",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  @types [
    %{
      key: "name",
      label: "Full name",
      type: :short_text,
      required: true,
      help: "As in your card"
    },
    %{key: "why", label: "Why", type: :long_text},
    %{key: "days", label: "Days", type: :number, required: true},
    %{key: "start", label: "First day", type: :date, required: true},
    %{key: "paid", label: "Paid", type: :yes_no, required: true},
    %{key: "kind", label: "Kind", type: :option, options: ["holidays", "leave"], required: true},
    %{key: "mail", label: "Mail", type: :email},
    %{key: "phone", label: "Phone", type: :phone}
  ]

  @good %{
    "name" => "Ana Gil",
    "why" => "Family\nvisit",
    "days" => "2,5",
    "start" => "2027-01-04",
    "paid" => "false",
    "kind" => "leave",
    "mail" => "ana@example.com",
    "phone" => "+34 600 000 000"
  }

  setup %{conn: conn} do
    McpHelpers.create_network(@network, @areas)
    marta = AuthHelpers.create_user()
    McpHelpers.add_member(@network, marta, "marta", ["role:partner"])
    {ana_conn, ana} = AuthHelpers.log_in(conn)
    McpHelpers.add_member(@network, ana, "ana", ["role:employee"])

    %{ana: ana_conn, marta: session(marta), users: %{"ana" => ana, "marta" => marta}}
  end

  defp session(user),
    do: Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => user.token})

  defp admin do
    user = AuthHelpers.create_user()
    McpHelpers.add_member(@network, user, "root", [], true)
    user.actor
  end

  # ── seeding, through the core ───────────────────────────────────────────────

  defp deps, do: WebHelpers.deps(@network)
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp draft!(extra \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "payroll", name: "Time off", fields: @types},
        extra
      )

    {:ok, %{form_id: id}} = Create.run(deps(), "marta", cmd)
    id
  end

  defp published!(extra \\ %{}) do
    id = draft!(extra)
    publish!(id)
    id
  end

  defp publish!(id),
    do: {:ok, _} = Publish.run(deps(), "marta", %{request_id: req(), id: id})

  defp pause!(id), do: {:ok, _} = Pause.run(deps(), "marta", %{request_id: req(), id: id})

  defp update!(id, changes),
    do:
      {:ok, _} =
        Update.run(deps(), "marta", Map.merge(%{request_id: req(), id: id}, changes))

  defp send!(id, data) do
    {:ok, %{submission_id: sid}} =
      Submit.run(deps(), "ana", %{request_id: req(), id: id, data: data}, %{origin: :web})

    sid
  end

  defp bag(id) do
    {:ok, page} = Submissions.run(deps(), "marta", %{id: id})
    page.submissions
  end

  @one [%{key: "name", label: "Full name", type: :short_text, required: true}]

  defp small!(extra \\ %{}), do: published!(Map.merge(%{fields: @one}, extra))

  defp revoke!(who) do
    {:ok, _} =
      RevokeRole.run(%{
        actor: admin(),
        network: @network,
        actor_id: who,
        roles: ["role:partner"],
        request_id: req()
      })
  end

  defp reads_rules!(role) do
    admin()

    {:ok, _} =
      UpdateRole.run(%{
        actor: Actor.user(McpHelpers.user_id_of(@network, "root"), ~w(networks.role.manage)),
        network: @network,
        role_id: role,
        set: [%{area: "rules", level: "read"}],
        request_id: req()
      })
  end

  defp remove!(who) do
    :ok =
      RemoveMember.run(%{actor: admin(), network: @network, actor_id: who, request_id: req()})
  end

  # ── the page ────────────────────────────────────────────────────────────────

  defp open(conn, id), do: live(conn, "/n/#{@network}/forms/#{id}")

  defp fill(view, values), do: view |> form("#form-fill", form_data: values) |> render_change()
  defp submit(view, values), do: view |> form("#form-fill", form_data: values) |> render_submit()

  defp value_of(view, selector) do
    view |> element(selector) |> render()
  end

  defp nonce(view) do
    [_, nonce] = Regex.run(~r/name="request" value="([^"]+)"/, render(view))
    nonce
  end

  describe "filling in" do
    test "FM27 no leak: a member who does not see the area sends and reads nothing of it", %{
      ana: ana
    } do
      id = small!(%{description: "Ask for days", privacy: "Only the partners read it"})
      send!(id, %{"name" => "Somebody Else"})

      {:ok, view, html} = open(ana, id)

      assert html =~ "Ask for days"
      assert html =~ "Only the partners read it"
      assert page_title(view) =~ "Time off"

      for hidden <- ["payroll", "role:partner", "Somebody Else", "submission_", "forms?form="] do
        refute html =~ hidden
      end

      after_send = submit(view, %{name: "Ana"})

      assert after_send =~ "form-received"
      refute after_send =~ "payroll"
      refute after_send =~ "Somebody Else"

      assert [%{id: sid, origin: :web, submitted_by: "ana", data: %{"name" => "Ana"}}, _] =
               bag(id)

      assert has_element?(view, "#form-reference", sid)

      view |> element("#form-again") |> render_click()
      assert has_element?(view, "#form-fill")
      submit(view, %{name: "Ana again"})
      assert length(bag(id)) == 3
    end

    test "FM27 a draft, paused, archived and missing form draw the same page", %{ana: ana} do
      draft = draft!()
      paused = small!(%{area: "front", name: "Paused secret"})
      pause!(paused)
      archived = small!(%{area: "store", name: "Archived secret"})
      {:ok, _} = Archive.run(deps(), "marta", %{request_id: req(), id: archived})

      pages =
        for id <- [draft, paused, archived, "form_999"] do
          {:ok, view, _} = open(ana, id)
          refute has_element?(view, "#form-fill")
          assert has_element?(view, "#form-closed")
          assert page_title(view) =~ "Formulario"
          view |> element("main") |> render()
        end

      assert [_] = Enum.uniq(pages)

      # no event sends anything through it
      {:ok, view, _} = open(ana, paused)
      render_submit(view, "send", %{"form_data" => %{"name" => "Ana"}})
      assert bag(paused) == []
    end

    test "FM27 every type is filled in, refused beside its field and corrected keeping the rest",
         %{ana: ana} do
      id = published!()
      {:ok, view, html} = open(ana, id)

      for %{key: key, label: label} <- @types do
        assert has_element?(view, "label[for=field-#{key}]", label)
        assert has_element?(view, "#field-#{key}[name='form_data[#{key}]']")
      end

      assert html =~ ~s(aria-describedby="field-name-help")

      bad = %{
        "name" => String.duplicate("x", 201),
        "why" => "Family",
        "days" => "two",
        "mail" => "ana",
        "phone" => "call me"
      }

      html = submit(view, bad)

      for key <- ~w(name days start paid kind mail phone) do
        assert has_element?(view, "#field-#{key}-error[role=alert]")
        assert has_element?(view, "#field-#{key}[aria-invalid=true]")
      end

      refute has_element?(view, "#field-why-error")
      assert html =~ ~s(aria-describedby="field-name-help field-name-error")
      assert value_of(view, "#field-why") =~ "Family"
      assert value_of(view, "#field-days") =~ ~s(value="two")
      assert_push_event(view, "focus", %{id: "field-name"})
      assert bag(id) == []

      # an error goes away once its field is right
      fill(view, Map.put(bad, "days", "3"))
      refute has_element?(view, "#field-days-error")
      assert has_element?(view, "#field-mail-error")

      for {key, wrong} <- [{"days", "1.000"}, {"days", "1e999"}] do
        submit(view, Map.put(@good, key, wrong))
        assert has_element?(view, "#field-#{key}-error")
      end

      submit(view, @good)
      assert has_element?(view, "#form-received")

      assert [%{data: data}] = bag(id)

      assert data == %{
               "name" => "Ana Gil",
               "why" => "Family\nvisit",
               "days" => 2.5,
               "start" => "2027-01-04",
               "paid" => false,
               "kind" => "leave",
               "mail" => "ana@example.com",
               "phone" => "+34 600 000 000"
             }
    end

    test "FM27 sending twice leaves one submission, also from two pages with the same request", %{
      ana: ana
    } do
      id = small!()
      {:ok, view, _} = open(ana, id)
      {:ok, other, _} = open(ana, id)
      request = nonce(view)

      # what a double click leaves in the queue of the page
      params = %{"form_data" => %{"name" => "Ana"}, "request" => request, "version" => "1"}
      render_submit(view, "send", params)
      render_submit(view, "send", params)
      assert length(bag(id)) == 1

      # a page that comes back after a reconnection keeps the id of its request
      render_change(other, "change", params)
      submit(other, %{name: "Ana"})
      assert has_element?(other, "#form-received")
      assert [%{id: first}] = bag(id)
      assert has_element?(other, "#form-reference", first)

      # the same request on another form is another request
      second = small!(%{area: "front"})
      {:ok, view, _} = open(ana, second)
      render_change(view, "change", params)
      submit(view, %{name: "Ana"})
      assert [%{id: sid}] = bag(second)
      assert sid != first
      assert has_element?(view, "#form-reference", sid)
    end

    test "FM23 forbidden data is said beside its field, and a full day says until when", %{
      ana: ana
    } do
      id = published!(%{fields: @one})
      update!(id, %{daily_limit: 1})
      {:ok, view, _} = open(ana, id)

      submit(view, %{name: "12345678Z"})
      assert has_element?(view, "#field-name-error")
      assert value_of(view, "#field-name") =~ "12345678Z"

      send!(id, %{"name" => "First of the day"})
      submit(view, %{name: "Ana"})
      tomorrow = Date.utc_today() |> Date.add(1)
      assert has_element?(view, "#form-notice", TejenteWeb.Format.date(tomorrow, "es"))
      assert value_of(view, "#field-name") =~ ~s(value="Ana")
    end

    test "FM28 another version published with the page open warns and keeps what fits", %{
      ana: ana
    } do
      id = published!()
      {:ok, view, _} = open(ana, id)
      fill(view, @good)

      changed = [
        %{key: "name", label: "Your name", type: :short_text, required: true},
        %{key: "why", label: "Why", type: :short_text},
        %{key: "kind", label: "Kind", type: :option, options: ["holidays"]},
        %{key: "room", label: "Room", type: :short_text}
      ]

      update!(id, %{fields: changed})
      publish!(id)
      send(view.pid, {:network_changed, @network})

      assert has_element?(view, "#form-changed")
      assert has_element?(view, "label[for=field-name]", "Your name")
      assert has_element?(view, "#field-room")
      refute has_element?(view, "#field-days")
      assert value_of(view, "#field-name") =~ ~s(value="Ana Gil")
      assert value_of(view, "#field-why") =~ "Family"
      refute value_of(view, "#field-kind") =~ "selected"
      assert bag(id) == []
    end

    test "FM28 sending before the page heard of the new version warns and sends nothing", %{
      ana: ana
    } do
      id = small!()
      {:ok, view, _} = open(ana, id)
      update!(id, %{name: "Time off 2027"})
      publish!(id)

      submit(view, %{name: "Ana"})

      assert has_element?(view, "#form-changed")
      assert has_element?(view, "h1", "Time off 2027")

      assert value_of(view, "#field-name") =~ ~s(value="Ana")
      assert bag(id) == []

      submit(view, %{name: "Ana"})
      assert [%{version: 2}] = bag(id)
    end

    test "FM28 a send drawn with the version before is not sent", %{ana: ana} do
      id = small!()
      {:ok, view, _} = open(ana, id)
      update!(id, %{name: "Time off 2027"})
      publish!(id)
      send(view.pid, {:network_changed, @network})
      render(view)

      render_submit(view, "send", %{"form_data" => %{"name" => "Ana"}, "version" => "1"})

      assert has_element?(view, "#form-changed")
      assert bag(id) == []
    end

    test "FM28 pausing it with the page open refuses the send and says so", %{ana: ana} do
      id = small!()
      {:ok, view, _} = open(ana, id)
      pause!(id)

      submit(view, %{name: "Ana"})

      assert has_element?(view, "#form-closed")
      assert bag(id) == []
    end

    test "FM29 who is no longer a member with the page open gets no name nor fields again", %{
      ana: ana
    } do
      id = small!(%{name: "Members only"})
      {:ok, view, _} = open(ana, id)
      submit(view, %{name: "Ana"})
      remove!("ana")

      assert {:error, {:redirect, %{to: "/networks"}}} = render_click(view, "again", %{})
    end

    # the sandbox shares one connection; calls that overlap in the database are FM11 in postgres/forms_test
    test "FM27 two sends started together from two pages leave one submission", %{ana: ana} do
      id = small!()
      {:ok, view, _} = open(ana, id)
      {:ok, other, _} = open(ana, id)

      params = %{
        "form_data" => %{"name" => "Ana"},
        "request" => nonce(view),
        "version" => "1"
      }

      render_change(other, "change", params)

      [view, other]
      |> Enum.map(fn page -> Task.async(fn -> render_submit(page, "send", params) end) end)
      |> Task.await_many()

      assert [%{id: sid}] = bag(id)
      assert has_element?(view, "#form-reference", sid)
      assert has_element?(other, "#form-reference", sid)
    end

    test "FM30 an id that is not text is a form that does not exist", %{ana: ana, marta: marta} do
      {:ok, view, _} = live(ana, "/n/#{@network}/forms/%FF")
      assert has_element?(view, "#form-closed")

      # in a query Plug refuses it before any page: a bad request, not a crash
      assert_raise Plug.Conn.InvalidQueryError, fn ->
        get(marta, "/n/#{@network}/forms?form=%FF")
      end
    end

    test "FM32 a change that fails reports the kind of failure and nothing typed", %{ana: ana} do
      id = small!()
      {:ok, view, _} = open(ana, id)

      # a form the page cannot read: what was typed reaches the function that fails
      :sys.replace_state(view.pid, fn %{socket: socket} = state ->
        form = %{socket.assigns.form | fields: [%{key: "name"}]}
        %{state | socket: %{socket | assigns: %{socket.assigns | form: form}}}
      end)

      log =
        capture_log(fn ->
          render_change(view, "change", %{"form_data" => %{"name" => "Zzsecreta-crash"}})
        end)

      assert log =~ "web form failed"
      refute log =~ "Zzsecreta"
      assert Process.alive?(view.pid)
    end

    test "FM32 the browser is told to remember nothing of the form", %{ana: ana} do
      {:ok, view, _} = open(ana, small!())
      assert has_element?(view, "#form-fill[autocomplete=off]")
    end

    test "FM30 what the form and its fields say is text, never markup", %{ana: ana} do
      evil = "<img src=x onerror=alert(1)>"

      id =
        small!(%{
          name: evil,
          description: "See https://evil.example",
          fields: [%{key: "a", label: evil, type: :option, options: [evil]}]
        })

      {:ok, _, html} = open(ana, id)
      refute html =~ "<img src=x"
      refute html =~ ~s(href="https://evil.example")
    end
  end

  describe "signing in" do
    test "FM31 who is signed out signs in and comes back to the form", %{users: users} do
      id = small!()
      path = "/n/#{@network}/forms/#{id}"

      conn = get(build_conn(), path)
      assert redirected_to(conn) == "/log-in"

      conn =
        post(conn, "/log-in", %{
          "user" => %{"email" => users["ana"].email, "password" => users["ana"].password}
        })

      assert redirected_to(conn) == path
      assert {:ok, view, _} = live(conn, path)
      assert has_element?(view, "#form-fill")
    end

    test "FM31 an address too long to keep in the session is not kept" do
      conn = get(build_conn(), "/n/#{@network}/forms/" <> String.duplicate("a", 5000))

      assert redirected_to(conn) == "/log-in"
      refute get_session(conn, "return_to")
    end

    test "FM31 who signs in with a temporary password comes back to the form too" do
      email = "temp-#{System.unique_integer([:positive])}@example.com"

      {:ok, %{temporary_password: password}} =
        CreateTemporaryUser.run(%{
          actor: Actor.user(Ecto.UUID.generate(), ["accounts.user.create_temporary"]),
          id: Ecto.UUID.generate(),
          email: email
        })

      path = "/n/#{@network}/forms/#{small!()}"
      conn = get(build_conn(), path) |> recycle()
      conn = post(conn, "/log-in", %{"user" => %{"email" => email, "password" => password}})
      assert redirected_to(conn) == "/change-password"

      new = "my own long passphrase"

      conn =
        post(recycle(conn), "/change-password", %{
          "user" => %{"password" => new, "password_confirmation" => new}
        })

      assert redirected_to(conn) == path
    end

    test "FM31 a member of another network gets nothing of it", %{conn: conn} do
      id = small!(%{name: "Only ours"})
      McpHelpers.create_network("elsewhere", [])
      {stranger, user} = AuthHelpers.log_in(conn)
      McpHelpers.add_member("elsewhere", user, "zoe", [])

      for path <- ["/n/#{@network}/forms/#{id}", "/n/#{@network}/forms"] do
        assert {:error, {:redirect, %{to: "/networks", flash: flash}}} = live(stranger, path)
        refute inspect(flash) =~ "Only ours"
      end

      # and by its id in their own network there is nothing
      {:ok, view, html} = live(stranger, "/n/elsewhere/forms/#{id}")
      assert has_element?(view, "#form-closed")
      refute html =~ "Only ours"
    end
  end

  describe "the forms page" do
    defp forms(conn, query \\ ""), do: live(conn, "/n/#{@network}/forms#{query}")

    test "FM29 a member sees the forms they may fill in and no bag", %{ana: ana, marta: marta} do
      closed = small!(%{name: "Of payroll"})
      listed = small!(%{area: "front", name: "Of the front"})
      hidden = small!(%{area: "vault", name: "Unlisted"})
      update!(hidden, %{visibility: :hidden})
      draft = draft!(%{area: "shop", name: "Not yet"})
      send!(listed, %{"name" => "Somebody"})

      {:ok, view, html} = forms(ana)
      assert has_element?(view, "#fill-#{listed} a[href='/n/#{@network}/forms/#{listed}']")
      refute has_element?(view, "#forms-managed")

      for text <- ["Of payroll", "Unlisted", "Not yet", "Somebody"], do: refute(html =~ text)

      {:ok, view, html} = forms(ana, "?form=#{listed}")
      assert has_element?(view, "#forms-missing")
      refute has_element?(view, "#bag")
      refute has_element?(view, "#form-desk")
      refute html =~ "Somebody"

      {:ok, view, _} = forms(marta)

      for id <- [closed, listed, hidden, draft],
          do: assert(has_element?(view, "#managed-#{id}"))

      assert has_element?(view, "#managed-#{listed} [data-waiting='1']")
    end

    test "FM29 who decides reads the bag, filters it and marks, with a warning before what has no undo",
         %{marta: marta} do
      id = published!()
      one = send!(id, Map.put(typed(), "name", "First one"))
      two = send!(id, Map.put(typed(), "name", "Second one"))

      {:ok, view, html} = forms(marta, "?form=#{id}")
      assert has_element?(view, "#form-address", "/n/#{@network}/forms/#{id}")
      assert has_element?(view, "#form-copy")
      assert has_element?(view, "#form-limit", "2 de 100")
      refute html =~ "First one"

      view |> element("#sent-#{one} button.cj-list-summary") |> render_click()
      assert has_element?(view, "#sent-#{one} dd", "First one")
      assert has_element?(view, "#sent-#{one}", "Versión 1")
      assert has_element?(view, "#sent-#{one}", "Por la web")

      view |> element("#process-#{one}") |> render_click()
      assert [_, %{state: :processed, id: ^one}] = bag(id)

      view |> element("#spam-#{one}") |> render_click()
      assert has_element?(view, "#confirm-text", "no se puede deshacer")
      view |> element("#confirm-cancel") |> render_click()
      refute has_element?(view, "#confirm")
      view |> element("#spam-#{one}") |> render_click()
      view |> element("#confirm-ok") |> render_click()
      assert [_, %{state: :spam}] = bag(id)

      view |> form("#bag-filters", f: %{state: "received"}) |> render_change()
      assert has_element?(view, "#sent-#{two}")
      refute has_element?(view, "#sent-#{one}")
      view |> form("#bag-filters", f: %{state: "", origin: "agent"}) |> render_change()
      assert has_element?(view, "#bag-empty")
      view |> form("#bag-filters", f: %{origin: "", to: "2000-01-01"}) |> render_change()
      assert has_element?(view, "#bag-empty")
      view |> form("#bag-filters", f: %{to: ""}) |> render_change()

      view |> element("#sent-#{two} button.cj-list-summary") |> render_click()
      view |> element("#delete-#{two}") |> render_click()
      assert has_element?(view, "#confirm-text", "para siempre")
      view |> element("#confirm-ok") |> render_click()
      assert [%{state: :deleted} = gone, _] = bag(id)
      refute gone[:data]
      refute render(view) =~ "Second one"
      refute has_element?(view, "#delete-#{two}")
    end

    test "FM29 pause and resume, and no resume while a draft waits", %{marta: marta} do
      id = small!()
      {:ok, view, _} = forms(marta, "?form=#{id}")

      view |> element("#form-pause") |> render_click()
      assert has_element?(view, "#form-desk [data-state=paused]")
      view |> element("#form-resume") |> render_click()
      assert has_element?(view, "#form-desk [data-state=published]")

      view |> element("#form-pause") |> render_click()
      update!(id, %{name: "Next year"})
      # the button was drawn before the draft: the event is refused all the same
      view |> element("#form-resume") |> render_click()
      assert has_element?(view, "#forms-error")
      assert has_element?(view, "#form-draft")
      refute has_element?(view, "#form-resume")
      assert has_element?(view, "#form-desk [data-state=paused]")
    end

    test "FM29 who stops being able to with the page open is refused and keeps nothing on it", %{
      marta: marta
    } do
      id = small!()
      sid = send!(id, %{"name" => "Private text"})
      {:ok, view, _} = forms(marta, "?form=#{id}")
      view |> element("#sent-#{sid} button.cj-list-summary") |> render_click()
      view |> element("#delete-#{sid}") |> render_click()

      admin = admin()

      {:ok, _} =
        RevokeRole.run(%{
          actor: admin,
          network: @network,
          actor_id: "marta",
          roles: ["role:partner"],
          request_id: req()
        })

      html = view |> element("#confirm-ok") |> render_click()

      refute html =~ "Private text"
      refute has_element?(view, "#bag")
      refute has_element?(view, "#form-desk")
      assert has_element?(view, "#forms-missing")

      for event <- ~w(pause resume more) do
        render_click(view, event, %{})
      end

      for act <- ~w(process spam delete) do
        render_click(view, "mark", %{"act" => act, "id" => sid})
        assert has_element?(view, "#forms-error")
      end

      {:ok, _} =
        Tejente.Networks.Memberships.Application.GrantRole.run(%{
          actor: admin,
          network: @network,
          actor_id: "marta",
          roles: ["role:partner"],
          request_id: req()
        })

      assert [%{state: :received, data: %{"name" => "Private text"}}] = bag(id)
    end

    test "FM29 who lost the role with the page open reads nothing sent since nor before", %{
      marta: marta
    } do
      id = small!(%{area: "front"})
      old = send!(id, %{"name" => "Sent before"})

      reads = [
        &(&1 |> form("#bag-filters", f: %{state: "received"}) |> render_change()),
        &render_patch(&1, "/n/#{@network}/forms?form=#{id}"),
        &(&1 |> element("#sent-#{old} button.cj-list-summary") |> render_click())
      ]

      views = for _ <- reads, do: marta |> forms("?form=#{id}") |> elem(1)
      revoke!("marta")
      new = send!(id, %{"name" => "Sent after"})

      for {view, read} <- Enum.zip(views, reads) do
        html = read.(view)

        refute html =~ "Sent before"
        refute html =~ "Sent after"
        refute has_element?(view, "#sent-#{new}")
        refute has_element?(view, "#bag")
        assert has_element?(view, "#forms-missing")
      end
    end

    test "FM32 the state of the forms page a crash report prints holds nothing that was sent", %{
      marta: marta
    } do
      id = small!()
      sid = send!(id, %{"name" => "Zzsecreta-received"})
      {:ok, view, _} = forms(marta, "?form=#{id}")
      view |> element("#sent-#{sid} button.cj-list-summary") |> render_click()
      assert has_element?(view, "#sent-#{sid} dd", "Zzsecreta-received")

      state = inspect(:sys.get_state(view.pid), limit: :infinity, printable_limit: :infinity)
      assert state =~ "TejenteWeb.Typed"
      refute state =~ "Zzsecreta"
    end

    test "FM29 a form is listed by its visibility and what the member does in its area", %{
      ana: ana,
      marta: marta
    } do
      listed = small!(%{area: "vault", name: "Listed from the vault"})
      update!(listed, %{visibility: :listed})

      reads_rules!("role:employee")
      hidden = small!(%{area: "rules", name: "Unlisted rules"})
      update!(hidden, %{visibility: :hidden})

      {:ok, view, _} = forms(ana)
      assert has_element?(view, "#fill-#{listed}")
      refute has_element?(view, "#fill-#{hidden}")

      # they do see the area: a form listed as its area is shows to them there
      update!(hidden, %{visibility: :inherit})
      {:ok, view, _} = forms(ana)
      assert has_element?(view, "#fill-#{hidden}")
      update!(hidden, %{visibility: :hidden})

      # who writes there sees it listed, and the page says so in those words
      {:ok, view, _} = forms(marta, "?form=#{hidden}")
      assert has_element?(view, "#form-desk", "Se lista solo a quien escribe en su área")
      {:ok, view, _} = forms(marta)
      assert has_element?(view, "#fill-#{hidden}")
    end

    test "FM29 the address is said to be copied by the button that copies it", %{marta: marta} do
      {:ok, view, _} = forms(marta, "?form=#{small!()}")
      assert has_element?(view, "#form-copy[data-copied='Copiado']")
    end

    test "FM29 a member who never could is refused every event", %{ana: ana} do
      id = small!(%{area: "front"})
      sid = send!(id, %{"name" => "Private text"})
      {:ok, view, _} = forms(ana)

      for act <- ~w(process spam delete) do
        html = render_click(view, "mark", %{"act" => act, "id" => sid})
        assert has_element?(view, "#forms-error")
        refute html =~ "Private text"
      end

      assert [%{state: :received}] = bag(id)
    end

    test "FM30 HTML and addresses that were sent come out as text, and big numbers short", %{
      marta: marta
    } do
      id = published!()
      evil = ~s|<script>alert(1)</script> <a href="https://evil.example">x</a> [y](https://md)|

      sid = send!(id, Map.merge(typed(), %{"why" => evil, "days" => 1.0e308}))
      {:ok, view, _} = forms(marta, "?form=#{id}")
      html = view |> element("#sent-#{sid} button.cj-list-summary") |> render_click()

      assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
      refute html =~ "<script>alert"
      refute html =~ ~s(href="https://evil.example")
      assert has_element?(view, "#sent-#{sid} dd", "1e308")
      refute has_element?(view, "#sent-#{sid} dd a")
      assert [%{data: %{"days" => days}}] = bag(id)
      # what is stored is the number that was sent, as the database keeps it
      assert days == String.to_integer("1" <> String.duplicate("0", 308))
    end
  end

  defp typed,
    do: %{
      "name" => "Ana",
      "days" => 2,
      "start" => "2027-01-04",
      "paid" => true,
      "kind" => "leave"
    }

  test "FM32 what is typed is in no log at debug: change, send, refusal and reconnection", %{
    ana: ana
  } do
    id = small!()
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      capture_log([level: :debug], fn ->
        {:ok, view, _} = open(ana, id)
        fill(view, %{name: "Zzsecreta-change"})
        submit(view, %{name: String.duplicate("Zzsecreta-long", 30)})
        submit(view, %{name: "12345678Z"})

        # form recovery: the browser sends what it had to a new page
        {:ok, again, _} = open(ana, id)

        render_change(again, "change", %{
          "form_data" => %{"name" => "Zzsecreta-recovered"},
          "request" => nonce(view),
          "version" => "0",
          "_target" => ["form_data", "name"]
        })

        submit(again, %{name: "Zzsecreta-sent"})
        assert has_element?(again, "#form-received")
      end)

    assert log =~ ~s(HANDLE EVENT "change")
    assert log =~ ~s(HANDLE EVENT "send")
    assert log =~ "[FILTERED]"
    refute log =~ "Zzsecreta"
    refute log =~ "12345678Z"
  end

  test "FM32 the state a crash report prints holds nothing of what was typed", %{ana: ana} do
    id = small!()
    {:ok, view, _} = open(ana, id)
    fill(view, %{name: "Zzsecreta-typed"})

    state = inspect(:sys.get_state(view.pid), limit: :infinity, printable_limit: :infinity)
    assert state =~ "TejenteWeb.Typed"
    refute state =~ "Zzsecreta"
  end

  test "FM32 nothing can be sent before the page is connected, so no value ends in an address", %{
    ana: ana
  } do
    id = small!()
    html = ana |> get("/n/#{@network}/forms/#{id}") |> html_response(200)

    assert html
           |> LazyHTML.from_document()
           |> LazyHTML.query("#form-fill button[type=submit][disabled]")
           |> Enum.count() == 1
  end

  test "FM33 the menu has the entry only for who has some form to fill in or manage", %{
    ana: ana,
    marta: marta
  } do
    {:ok, view, _} = live(ana, "/n/#{@network}")
    refute has_element?(view, "#tile-forms")

    draft!()
    {:ok, view, _} = live(marta, "/n/#{@network}")
    assert has_element?(view, "#tile-forms[href='/n/#{@network}/forms']")
    {:ok, view, _} = live(ana, "/n/#{@network}")
    refute has_element?(view, "#tile-forms")

    small!(%{area: "front"})
    {:ok, view, _} = live(ana, "/n/#{@network}")
    assert has_element?(view, "#tile-forms")
  end

  test "FM21 the waiting submissions of Today lead to the forms page", %{
    marta: marta,
    users: users
  } do
    id = small!()
    send!(id, %{"name" => "Ana"})
    perms = McpHelpers.member_permissions()
    AuthHelpers.with_api_key_of(build_conn(), users["marta"], perms, @network)

    {:ok, view, _} = live(marta, "/n/#{@network}/today")
    link = "#today-form a[href='/n/#{@network}/forms?form=#{id}']"
    {:ok, page, _} = view |> element(link) |> render_click() |> follow_redirect(marta)
    assert has_element?(page, "#form-desk")
  end

  test "FM29 the lists read the same with one form or with four", %{marta: marta} do
    queries = fn ->
      {_, statements} =
        Tejente.Knowledge.Test.QueryCount.count(fn -> {:ok, _, _} = forms(marta) end,
          of: :all
        )

      Enum.count(statements)
    end

    send!(small!(), %{"name" => "Ana"})
    with_one = queries.()

    for area <- ~w(front store shop), do: send!(small!(%{area: area}), %{"name" => "Ana"})

    assert queries.() == with_one
  end

  test "FM34 the two pages are in English too", %{ana: ana, marta: marta} do
    id = published!()

    english = fn conn -> Plug.Conn.put_req_header(conn, "accept-language", "en") end

    {:ok, view, html} = open(english.(ana), id)
    assert html =~ ~s(lang="en")
    assert has_element?(view, "button[type=submit]", "Send")
    submit(view, %{})
    assert has_element?(view, "#field-name-error", "This field is required.")

    {:ok, _, html} = forms(english.(marta), "?form=#{id}")
    assert html =~ "Address to share"
    assert html =~ "What was sent"
  end
end
