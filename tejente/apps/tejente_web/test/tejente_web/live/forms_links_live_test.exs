defmodule TejenteWeb.FormsLinksLiveTest do
  # FM71-FM73 (SPRINT-168, ADR-153): the open links on the management page, what the pages say of who sent,
  # and spam by link, in networks this test creates.
  use TejenteWeb.Test.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Tejente.Knowledge.Forms.Application.{
    Create,
    LinkCreate,
    Publish,
    Submissions,
    SubmitByLink
  }

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias Tejente.Networks.Memberships.Application.RevokeRole
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @network "linkpages"
  @areas [
    %{
      "id" => "payroll",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    },
    # everybody sees it, who does not decide there too
    %{
      "id" => "lobby",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "internal"}
    }
  ]
  @fields [%{key: "name", label: "Full name", type: :short_text, required: true}]

  setup do
    McpHelpers.create_network(@network, @areas)
    %{marta: sign_in("marta", ["role:partner"])}
  end

  defp sign_in(actor_id, roles) do
    user = AuthHelpers.create_user()
    McpHelpers.add_member(@network, user, actor_id, roles)

    Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => user.token})
    |> put_req_header("accept-language", "en")
  end

  defp deps, do: WebHelpers.deps(@network)
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp form!(extra \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "payroll", name: "Time off", fields: @fields},
        extra
      )

    {:ok, %{form_id: id}} = Create.run(deps(), "marta", cmd)
    {:ok, _} = Publish.run(deps(), "marta", %{request_id: req(), id: id})
    id
  end

  defp link!(form, name \\ "Website") do
    {:ok, %{link_id: id, token: token}} =
      LinkCreate.run(deps(), "marta", %{request_id: req(), id: form, name: name})

    {id, token.()}
  end

  defp send!(token, name \\ "Zyxanon") do
    input = %{
      token: token,
      request_id: "req-#{req()}-0000000000",
      version: 1,
      data: %{"name" => name}
    }

    {:ok, %{submission_id: id}} = SubmitByLink.run(deps(), input)
    id
  end

  defp states(form) do
    {:ok, page} = Submissions.run(deps(), "marta", %{id: form})
    Map.new(page.submissions, &{&1.id, &1.state})
  end

  defp open(conn, form, query \\ ""), do: live(conn, "/n/#{@network}/forms?form=#{form}#{query}")

  defp create(view, params),
    do: view |> form("#link-new", link: params) |> render_submit()

  defp revoke_role! do
    admin = sign_up_admin()

    {:ok, _} =
      RevokeRole.run(%{
        actor: admin,
        network: @network,
        actor_id: "marta",
        roles: ["role:partner"],
        request_id: req()
      })
  end

  defp sign_up_admin do
    user = AuthHelpers.create_user()
    McpHelpers.add_member(@network, user, "root", [], true)
    %Actor{} = user.actor
  end

  test "FM73 a new link is shown once, never printed and gone when the page is left", %{
    marta: marta
  } do
    form = form!()
    {:ok, view, html} = open(marta, form)
    assert html =~ "It has no open link."

    html = create(view, %{name: "Shop window", limit: "5"})
    [_, token] = Regex.run(~r|/f#linkpages\.([A-Za-z0-9_-]{43})<|, html)
    assert html =~ "not shown again"
    assert html =~ "0 of 5 today (UTC)"

    refute inspect(:sys.get_state(view.pid), limit: :infinity, printable_limit: :infinity) =~
             token

    # it opens the form
    body = Jason.encode!(%{network: @network, token: token})

    opened =
      build_conn() |> put_req_header("content-type", "application/json") |> post("/f/open", body)

    assert opened.status == 200

    view |> element("#new-link-done") |> render_click()
    refute render(view) =~ token

    html = create(view, %{name: "Another"})
    [_, other] = Regex.run(~r|/f#linkpages\.([A-Za-z0-9_-]{43})<|, html)
    render_patch(view, "/n/#{@network}/forms?form=#{form}&state=spam")
    refute render(view) =~ other

    state = :sys.get_state(view.pid)
    assert state.socket.assigns.new_link == nil

    {:ok, _again, html} = open(marta, form)
    refute html =~ token
    refute html =~ "/f#"
  end

  test "FM73 a link is revoked after confirming, and a wrong one says why", %{marta: marta} do
    form = form!()
    {link, _} = link!(form)
    {:ok, view, _} = open(marta, form)

    assert create(view, %{name: " ", limit: "0"}) =~ "A name of up to 100 characters"
    assert create(view, %{name: "Old", ends: "2001-01-01"}) =~ "an end that has not passed"

    view |> element("#link_revoke-#{link}") |> render_click()
    assert has_element?(view, "#confirm-ok")
    view |> element("#confirm-ok") |> render_click()
    assert render(view) =~ "The link is revoked"
    assert has_element?(view, ~s(#link-#{link} [data-state=revoked]))
    refute has_element?(view, "#link_revoke-#{link}")
  end

  test "FM78 the daily limit of an open link is changed in its row, and a closed one has no control",
       %{marta: marta} do
    form = form!()
    {link, token} = link!(form)
    send!(token)
    {:ok, view, _} = open(marta, form)

    change = fn limit ->
      view |> form("#link-limit-#{link}", %{"limit" => limit}) |> render_submit()
    end

    assert change.("5") =~ "The daily limit of the link is changed."
    assert view |> element("#link-#{link} [data-use]") |> render() =~ "1 of 5 today"
    assert change.("3") =~ "1 of 3 today"

    html = render_submit(view, "link_update", %{"link" => link, "limit" => "0", "request" => "x"})
    assert html =~ "A daily limit goes from 1 to 1,000"

    view |> element("#link_revoke-#{link}") |> render_click()
    view |> element("#confirm-ok") |> render_click()
    refute has_element?(view, "#link-limit-#{link}")
  end

  test "FM73 whoever stops deciding with the page open creates, revokes and reads nothing", %{
    marta: marta
  } do
    form = form!()
    {link, token} = link!(form)
    send!(token)
    {:ok, maker, _} = open(marta, form)
    {:ok, revoker, _} = open(marta, form)
    {:ok, lister, _} = open(marta, form, "&link=#{link}")
    {:ok, patcher, _} = open(marta, form)
    revoke_role!()

    html = create(maker, %{name: "Late"})
    refute html =~ "/f#"

    html = render_click(revoker, "link_revoke", %{"id" => link})
    assert html =~ "not allowed" or html =~ "no such form"

    change = %{"link" => link, "limit" => "1000", "request" => "late"}
    render_submit(lister, "link_update", change)
    assert [%{daily_limit: 100}] = deps().forms.list_links(deps().scope, form)

    html = render_click(lister, "spam_link", %{})
    refute html =~ "spam-preview"

    html = render_patch(patcher, "/n/#{@network}/forms?form=#{form}&link=#{link}")
    assert html =~ "no such form"
    refute html =~ "Website"

    # the links are as they were
    seeder = sign_in("noa", ["role:partner"])
    {:ok, _, html} = open(seeder, form)
    assert html =~ "Website"
    refute html =~ "Late"
    assert html =~ ~s(data-state="active")
  end

  test "FM30 a date that was sent is shown as the language writes it, and kept as it was", %{
    marta: marta
  } do
    {:ok, created} =
      Propose.run(deps(), "marta", %{
        request_id: req(),
        area: "payroll",
        name: "Time off requests",
        phases: [
          %{name: "Ask", responsible: %{person: "marta"}, closes: "Asked", work_title: "Look"}
        ]
      })

    {:ok, _} =
      Decide.run(deps(), "marta", %{
        request_id: req(),
        ids: [created.version_id],
        action: :approve
      })

    fields = [
      %{key: "day", label: "First day", type: :date},
      %{key: "note", label: "Note", type: :short_text}
    ]

    form =
      form!(%{
        fields: fields,
        destination: %{workflow_id: created.workflow_id, highlights: ["day", "note"]}
      })

    {_, token} = link!(form)

    {:ok, %{submission_id: id}} =
      SubmitByLink.run(deps(), %{
        token: token,
        request_id: "request-0123456789",
        version: 1,
        data: %{"day" => "2027-03-01", "note" => "2027-03-02"}
      })

    sent = deps().forms.get_submission(deps().scope, id)
    assert sent.data["day"] == "2027-03-01"
    work_id = hd(deps().cases.get(deps().scope, sent.case_id).steps).work_id

    {:ok, bag, _} = open(marta, form)
    opened = bag |> element("#sent-#{id} button.cj-list-summary") |> render_click()

    pages =
      for path <- [
            "/n/#{@network}/submissions/#{id}",
            "/n/#{@network}/cases/#{sent.case_id}",
            "/n/#{@network}/work/#{work_id}"
          ] do
        {:ok, view, _} = live(marta, path)
        render(view)
      end

    for html <- [opened | pages] do
      # nothing of the template is inside what keeps its lines
      values = html |> LazyHTML.from_fragment() |> LazyHTML.query(".cj-form-value")
      assert Enum.map(values, &LazyHTML.text/1) == ["Mar 1, 2027", "2027-03-02"]
      assert html =~ "Mar 1, 2027"
      refute html =~ "2027-03-01"
      # a text that looks like a date is left as written
      assert html =~ "2027-03-02"
    end
  end

  test "FM72 spam by link and dates marks what the list showed, not what came after", %{
    marta: marta
  } do
    form = form!()
    {link, token} = link!(form)
    {_, other} = link!(form, "Campaign")
    first = send!(token)
    second = send!(token)
    kept = send!(other)
    today = Date.to_iso8601(Date.utc_today())

    {:ok, view, html} = open(marta, form, "&link=#{link}&from=#{today}&to=#{today}")
    assert html =~ first
    refute html =~ kept

    view |> element("#bag-spam-link") |> render_click()
    assert has_element?(view, "#spam-preview")
    late = send!(token)
    view |> element("#spam-all") |> render_click()

    states = states(form)
    assert states[first] == :spam
    assert states[second] == :spam
    assert states[late] == :received
    assert states[kept] == :received

    {:ok, view, _} = open(marta, form, "&link=#{link}&to=2001-01-01")
    assert view |> element("#bag-spam-link") |> render_click() =~ "nothing to mark"
  end

  test "FM71 the bag, the submission, its case and its work say first that nobody was identified",
       %{marta: marta} do
    {:ok, created} =
      Propose.run(deps(), "marta", %{
        request_id: req(),
        area: "payroll",
        name: "Time off requests",
        phases: [
          %{name: "Ask", responsible: %{person: "marta"}, closes: "Asked", work_title: "Look"}
        ]
      })

    {:ok, _} =
      Decide.run(deps(), "marta", %{
        request_id: req(),
        ids: [created.version_id],
        action: :approve
      })

    form = form!(%{destination: %{workflow_id: created.workflow_id}})
    {_, token} = link!(form, "Shop <b>window</b>")
    id = send!(token)
    said = "Received by an open form, not identified: Shop &lt;b&gt;window&lt;/b&gt;"

    {:ok, view, html} = open(marta, form)
    assert html =~ said

    assert view |> element("#sent-#{id} button.cj-list-summary") |> render_click() =~
             "data-origin"

    {:ok, _, html} = live(marta, "/n/#{@network}/submissions/#{id}")
    assert html =~ said

    sent = deps().forms.get_submission(deps().scope, id)
    case_id = sent.case_id
    work_id = hd(deps().cases.get(deps().scope, case_id).steps).work_id

    for path <- ["/n/#{@network}/cases/#{case_id}", "/n/#{@network}/work/#{work_id}"] do
      {:ok, view, _} = live(marta, path)
      html = render(view)
      assert html =~ said
      assert :binary.match(html, "came-origin") < :binary.match(html, "came-by-form")
    end
  end

  test "FM71 who sees a case but may not read what was sent is not told which link it came by", %{
    marta: marta
  } do
    phase = %{name: "Ask", responsible: %{person: "marta"}, closes: "Asked", work_title: "Look"}
    cmd = %{request_id: req(), area: "lobby", name: "Visits", phases: [phase]}
    {:ok, created} = Propose.run(deps(), "marta", cmd)
    ok = %{request_id: req(), ids: [created.version_id], action: :approve}
    {:ok, _} = Decide.run(deps(), "marta", ok)

    form = form!(%{area: "lobby", destination: %{workflow_id: created.workflow_id}})
    {_, token} = link!(form, "Back door")
    id = send!(token)
    sent = deps().forms.get_submission(deps().scope, id)
    work_id = hd(deps().cases.get(deps().scope, sent.case_id).steps).work_id
    ana = sign_in("ana", ["role:employee"])
    said = "Received by an open form, not identified"

    for path <- ["/n/#{@network}/cases/#{sent.case_id}", "/n/#{@network}/work/#{work_id}"] do
      {:ok, view, _} = live(ana, path)
      html = render(view)
      assert view |> element("#came-origin") |> render() =~ said
      refute html =~ "Back door"
      {:ok, view, _} = live(marta, path)
      assert view |> element("#came-origin") |> render() =~ "#{said}: Back door"
    end
  end
end
