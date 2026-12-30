defmodule TejenteWeb.FormsCaseLiveTest do
  # FM54-FM56 (SPRINT-167): the data of a form beside the pages of the case and its works, the page of a
  # submission, and the forms page with cases and spam, in a network this test creates.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Cases.Application.Get, as: CaseGet
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Forms.Application.{Create, GetSubmission, Publish, Submit}
  alias Tejente.Knowledge.Work.Application.Update, as: WorkUpdate
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias Tejente.Networks.Memberships.Application.{RemoveMember, RevokeRole}
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @areas [
    %{
      "id" => "front",
      "owner" => "role:partner",
      "policy" => %{"level" => "open"}
    }
  ]

  defmodule Crashed do
    @moduledoc "The server dies between storing the submission and opening its case."
    def open(_d, _id, _opts), do: {:ok, :nothing}
  end

  setup %{conn: conn} do
    network = "fcase#{System.unique_integer([:positive])}"
    McpHelpers.create_network(network, @areas)
    marta = AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    {ana_conn, ana} = AuthHelpers.log_in(conn)
    McpHelpers.add_member(network, ana, "ana", ["role:employee"])
    Process.put(:network, network)

    workflow = workflow!()

    {:ok, %{form_id: form}} =
      Create.run(deps(), "marta", %{
        request_id: req(),
        area: "front",
        name: "Time off",
        fields: [
          %{key: "name", label: "Full name", type: :short_text, required: true},
          %{key: "why", label: "Why", type: :long_text}
        ],
        destination: %{workflow_id: workflow, highlights: ["why"]}
      })

    {:ok, _} = Publish.run(deps(), "marta", %{request_id: req(), id: form})

    %{
      network: network,
      form: form,
      ana: ana_conn,
      marta: Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => marta.token})
    }
  end

  defp network, do: Process.get(:network)
  defp deps, do: WebHelpers.deps(network())
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp workflow! do
    {:ok, created} =
      Propose.run(deps(), "marta", %{
        request_id: req(),
        area: "front",
        name: "Requests",
        phases: [
          %{
            name: "Ask",
            responsible: %{person: "ana"},
            closes: "Asked",
            work_title: "Ask {case}"
          }
        ]
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(deps(), "marta", %{
        request_id: req(),
        ids: [created.version_id],
        action: :approve
      })

    created.workflow_id
  end

  @data %{"name" => "Zyxname", "why" => "Zyxwhy"}

  defp send!(form, data \\ @data) do
    {:ok, %{submission_id: sid}} =
      Submit.run(deps(), "marta", %{request_id: req(), id: form, data: data}, %{origin: :web})

    sid
  end

  defp opened(sid) do
    {:ok, %{case_id: case_id}} = GetSubmission.run(deps(), "marta", %{id: sid})
    {:ok, %{steps: [%{work_id: work} | _]}} = CaseGet.run(deps(), "marta", %{id: case_id})
    {case_id, work}
  end

  defp changed(view) do
    send(view.pid, {:network_changed, network()})
    render(view)
  end

  defp reassign!(work) do
    cmd = %{request_id: req(), id: work, assign: ["marta"], unassign: ["ana"]}
    key = %{key: "marta", key_id: "marta", available: ["marta"], decide: true}
    {:ok, _} = WorkUpdate.run(deps(), "marta", cmd, key)
  end

  defp pages(c, case_id, work),
    do: ["/n/#{c.network}/work/#{work}", "/n/#{c.network}/cases/#{case_id}"]

  test "FM54 the work and the case show the highlighted fields and lead to the submission", c do
    sid = send!(c.form)
    {case_id, work} = opened(sid)

    for path <- pages(c, case_id, work) do
      {:ok, view, html} = live(c.ana, path)
      assert has_element?(view, "#came-by-form dd", "Zyxwhy")
      refute html =~ "Zyxname"
      assert has_element?(view, ~s|#submission-link[href="/n/#{c.network}/submissions/#{sid}"]|)
    end

    {:ok, view, _} = live(c.ana, "/n/#{c.network}/submissions/#{sid}")
    assert has_element?(view, "#submission dd", "Zyxname")
    assert has_element?(view, "#submission-case")
  end

  test "FM55 the right lost with the page open takes the data away", c do
    sid = send!(c.form)
    {case_id, work} = opened(sid)
    open = for path <- pages(c, case_id, work), do: elem(live(c.ana, path), 1)
    {:ok, submission, _} = live(c.ana, "/n/#{c.network}/submissions/#{sid}")
    reassign!(work)

    for view <- open do
      html = changed(view)
      refute html =~ "Zyxwhy"
      assert has_element?(view, "#came-by-form")
      refute has_element?(view, "#submission-link")
    end

    refute changed(submission) =~ "Zyxname"
    assert has_element?(submission, "#submission-missing")
  end

  test "FM55 an event of the page reads the right again, a keystroke reads nothing", c do
    sid = send!(c.form)
    {_case_id, work} = opened(sid)
    {:ok, view, html} = live(c.ana, "/n/#{c.network}/work/#{work}")
    assert html =~ "Zyxwhy"
    reassign!(work)
    # nothing new is shown by typing: what is on screen is what was read
    assert render_change(view, "note_typed", %{"note" => %{"text" => "a"}}) =~ "Zyxwhy"
    refute render_click(view, "dialog_close") =~ "Zyxwhy"
  end

  test "FM55 who stops being a member is taken out of the page", c do
    sid = send!(c.form)
    {_case_id, work} = opened(sid)
    {:ok, view, _} = live(c.ana, "/n/#{c.network}/work/#{work}")
    admin = AuthHelpers.create_user()
    McpHelpers.add_member(c.network, admin, "root", [], true)

    :ok =
      RemoveMember.run(%{
        actor: admin.actor,
        network: c.network,
        actor_id: "ana",
        request_id: req()
      })

    send(view.pid, {:network_changed, c.network})
    assert_redirect(view, "/networks")
  end

  test "FM55 a page opened without the right holds nothing of it", c do
    sid = send!(c.form)
    {case_id, work} = opened(sid)
    reassign!(work)

    for path <- pages(c, case_id, work) ++ ["/n/#{c.network}/submissions/#{sid}"] do
      {:ok, view, html} = live(c.ana, path)
      refute html =~ "Zyx"

      refute inspect(:sys.get_state(view.pid), limit: :infinity, printable_limit: :infinity) =~
               "Zyx"
    end
  end

  # the words a page shows, without its markup
  defp words(html),
    do:
      html
      |> String.replace(~r/<(script|style)[\s\S]*?<\/(script|style)>/, " ")
      |> String.replace(~r/<[^>]*>/, " ")

  test "FM58 no screen shows the id of the network as the name of an author", c do
    sid = send!(c.form)
    {case_id, work} = opened(sid)
    n = "/n/#{c.network}"

    for conn <- [c.marta, c.ana],
        path <-
          ~w(/today /activity /work /cases /decide) ++ ["/work/#{work}", "/cases/#{case_id}"] do
      {:ok, view, _} = live(conn, n <> path)
      shown = view |> render_async() |> words()
      assert {path, Regex.run(~r/.{0,60}\bsystem\b.{0,30}/u, shown)} == {path, nil}
    end
  end

  test "FM56 the forms page: the case of each one, and several as spam after listing them", c do
    first = send!(c.form)
    second = send!(c.form)
    {_case, work} = opened(second)
    reassign!(work)
    {:ok, view, _} = live(c.marta, "/n/#{c.network}/forms?form=#{c.form}")

    view |> element("#pick-#{first}") |> render_click()
    view |> element("#pick-#{second}") |> render_click()
    view |> element("#bag-spam") |> render_click()
    assert has_element?(view, ~s|#spam-preview li[data-case="cancel"]|)
    assert has_element?(view, ~s|#spam-preview li[data-case="left"]|)
    {:ok, %{state: :processed}} = GetSubmission.run(deps(), "marta", %{id: first})

    view |> element("#spam-all") |> render_click()
    refute has_element?(view, "#spam-preview")
    assert has_element?(view, "#forms-info")
    assert {:ok, %{state: :spam}} = GetSubmission.run(deps(), "marta", %{id: first})
    assert {:ok, %{state: :spam}} = GetSubmission.run(deps(), "marta", %{id: second})
  end

  test "FM56 the button of a submission still without its case says it opens one", c do
    crashed = %{deps() | case_opener: Crashed}
    cmd = %{request_id: req(), id: c.form, data: @data}
    {:ok, %{submission_id: sid}} = Submit.run(crashed, "marta", cmd, %{origin: :web})
    {:ok, view, _} = live(c.marta, "/n/#{c.network}/forms?form=#{c.form}")
    view |> element("#sent-#{sid} button.cj-list-summary") |> render_click()
    assert has_element?(view, "#process-#{sid}", "Abrir su caso")
    view |> element("#process-#{sid}") |> render_click()
    assert {:ok, %{case_id: _}} = GetSubmission.run(deps(), "marta", %{id: sid})
  end

  test "FM56 bulk spam asks who decides again at each step", c do
    sid = send!(c.form)
    {:ok, view, _} = live(c.marta, "/n/#{c.network}/forms?form=#{c.form}")
    view |> element("#pick-#{sid}") |> render_click()
    view |> element("#bag-spam") |> render_click()
    admin = AuthHelpers.create_user()
    McpHelpers.add_member(c.network, admin, "root", [], true)

    {:ok, _} =
      RevokeRole.run(%{
        actor: admin.actor,
        network: c.network,
        actor_id: "marta",
        roles: ["role:partner"],
        request_id: req()
      })

    render_click(view, "spam_all")
    assert has_element?(view, "#forms-missing")
    refute render(view) =~ "Zyx"
  end
end
