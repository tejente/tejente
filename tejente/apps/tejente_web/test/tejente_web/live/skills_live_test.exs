defmodule TejenteWeb.SkillsLiveTest do
  # SK29, SK31: the panel of skills. Who decides in an area sees who carries each version, who is late and by
  # when, what waits for approval and what is archived; everybody else only the catalog; and nothing of an area
  # the person does not see.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Skills.Application.{Archive, Install, Publish, Report}
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{"id" => "rules", "owner" => "role:editor", "policy" => %{"level" => "open"}},
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  setup %{conn: conn} do
    WebHelpers.with_vault()
    network = McpHelpers.create_network("estudio", @areas)

    marta = AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    {ana_conn, ana} = AuthHelpers.log_in(conn)
    McpHelpers.add_member(network, ana, "ana", [])
    {luis_conn, luis} = AuthHelpers.log_in(build_conn())
    McpHelpers.add_member(network, luis, "luis", [])
    {eva_conn, eva} = AuthHelpers.log_in(build_conn())
    McpHelpers.add_member(network, eva, "eva", ["role:editor"])

    owner_conn =
      Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => marta.token})

    %{
      owner: owner_conn,
      ana: ana_conn,
      luis: luis_conn,
      eva: eva_conn,
      d: WebHelpers.deps(network)
    }
  end

  defp publish!(d, version, content, fields \\ %{}) do
    {as, fields} = Map.pop(Map.new(fields), :as, "ana")

    {:ok, r} =
      Publish.run(
        d,
        as,
        Map.merge(
          %{
            request_id: unique(),
            area: "projects",
            name: "review-plans",
            version: version,
            file: %{content: content, name: "p.zip", media_type: "application/zip"},
            confirm: true
          },
          fields
        ),
        %{key: "claude-code", key_id: "key_ana"}
      )

    r
  end

  defp approve!(d, r, extra \\ %{}) do
    {as, extra} = Map.pop(extra, :as, "marta")

    {:ok, %{results: [res]}} =
      Decide.run(
        d,
        as,
        Map.merge(%{request_id: unique(), ids: [r.version_id], action: :approve}, extra)
      )

    assert %{ok: true} = res
  end

  defp carry!(d, actor, version, content, key) do
    cmd = %{
      area: "projects",
      name: "review-plans",
      version: version,
      sha256: TargetKind.fingerprint(content)
    }

    assert {:ok, _} = Report.run(d, actor, cmd, %{key: key, key_id: "id_" <> key})
  end

  defp unique, do: "r-#{System.unique_integer([:positive])}"
  defp tomorrow, do: Date.utc_today() |> Date.add(1) |> Date.to_iso8601()
  # the screen writes dates as the language does (I18N3): `18 dic 2026` in Spanish
  defp tomorrow_shown,
    do: Date.utc_today() |> Date.add(1) |> TejenteWeb.Format.date("es")

  test "SK29 who decides sees the official version, who carries each one, who is late by when and what waits",
       %{owner: conn, d: d} do
    approve!(d, publish!(d, "1.0.0", "one"))
    approve!(d, publish!(d, "2.0.0", "two"), %{level: :required, deadline: tomorrow()})
    carry!(d, "ana", "1.0.0", "one", "claude-code")
    carry!(d, "luis", "2.0.0", "two", "muse")
    publish!(d, "3.0.0", "three")

    {:ok, view, html} = live(conn, "/n/estudio/skills")

    assert html =~ "Skills"
    assert has_element?(view, "#skills-catalog", "review-plans")
    assert has_element?(view, "#skills-catalog [data-level=required]", "obligatoria")
    assert has_element?(view, "#skills-catalog", "2.0.0")
    assert has_element?(view, "#skills-catalog", tomorrow_shown())

    # who carries what
    assert has_element?(view, "#skills-carriers", "claude-code")
    assert has_element?(view, "#skills-carriers", "muse")

    # who is late, with the deadline
    assert has_element?(view, "#skills-behind", "ana")
    assert has_element?(view, "#skills-behind", "1.0.0")
    assert has_element?(view, "#skills-behind", tomorrow_shown())
    refute has_element?(view, "#skills-behind", "luis")

    # who has nothing
    assert has_element?(view, "#skills-missing", "marta")

    # what waits for approval
    assert has_element?(view, "#skills-pending", "3.0.0")
    assert has_element?(view, "#skills-pending", "ana")
    assert has_element?(view, "#skills-archived-empty")
  end

  test "SK29 a deadline that passed is marked with a word and a symbol, not by colour alone", %{
    owner: conn,
    d: d
  } do
    approve!(d, publish!(d, "1.0.0", "one"))
    r2 = publish!(d, "2.0.0", "two")
    approve!(d, r2, %{level: :required, deadline: Date.to_iso8601(Date.utc_today())})
    carry!(d, "ana", "1.0.0", "one", "claude-code")

    # the day the deadline was today has passed: move it back by hand, the way time would
    d.uow.in_area(d.scope, "projects", fn tx ->
      version = d.skills.get_version(tx, r2.version_id)
      :ok = d.skills.save_version(tx, %{version | deadline: Date.add(Date.utc_today(), -1)})
    end)

    {:ok, view, _} = live(conn, "/n/estudio/skills")
    assert has_element?(view, "#skills-behind [data-overdue]", "vencida")
  end

  test "SK29 who cannot decide sees only the catalog: no people, no pending versions, no archived skills",
       %{ana: conn, d: d} do
    approve!(d, publish!(d, "1.0.0", "one"), %{level: :required})
    carry!(d, "luis", "1.0.0", "one", "muse")
    publish!(d, "2.0.0", "two")

    other = publish!(d, "1.0.0", "old", %{name: "old-skill"})
    approve!(d, other)

    assert {:ok, _} =
             Archive.run(d, "marta", %{request_id: unique(), area: "projects", name: "old-skill"})

    {:ok, view, html} = live(conn, "/n/estudio/skills")

    assert has_element?(view, "#skills-catalog", "review-plans")
    assert has_element?(view, "#skills-catalog", "1.0.0")
    refute has_element?(view, "#skills-catalog", "old-skill")

    for id <- ~w(#skills-carriers #skills-behind #skills-missing #skills-pending #skills-archived) do
      refute has_element?(view, id)
    end

    assert has_element?(view, "#skills-catalog-only")
    # nobody's name, no pending version, nothing archived
    refute html =~ "luis"
    refute html =~ "2.0.0"
    refute html =~ "old-skill"
  end

  test "SK29 a skill of an area the person does not see is not on the page, for anyone", %{
    owner: owner,
    ana: ana,
    d: d
  } do
    r = publish!(d, "1.0.0", "x", %{area: "secret", name: "secret-plans", as: "marta"})
    approve!(d, r)

    {:ok, _view, html} = live(owner, "/n/estudio/skills")
    assert html =~ "secret-plans"

    {:ok, _view, html} = live(ana, "/n/estudio/skills")
    refute html =~ "secret-plans"
    refute html =~ "secret"
  end

  test "SK29 the empty states say what there is and what to do", %{owner: owner, ana: ana} do
    {:ok, view, _} = live(owner, "/n/estudio/skills")
    assert has_element?(view, "#skills-empty", "Todavía no hay skills")
    assert has_element?(view, "#skills-pending-empty")
    assert has_element?(view, "#skills-archived-empty")

    {:ok, view, _} = live(ana, "/n/estudio/skills")
    assert has_element?(view, "#skills-empty", "Todavía no hay skills")
  end

  test "SK29 an archived skill goes to the archived list of who decides, with who and why", %{
    owner: conn,
    d: d
  } do
    approve!(d, publish!(d, "1.0.0", "one"))

    assert {:ok, _} =
             Archive.run(d, "marta", %{
               request_id: unique(),
               area: "projects",
               name: "review-plans",
               reason: "Sustituida"
             })

    {:ok, view, _} = live(conn, "/n/estudio/skills")
    refute has_element?(view, "#skills-catalog", "review-plans")
    assert has_element?(view, "#skills-archived", "review-plans")
    assert has_element?(view, "#skills-archived", "Sustituida")
    assert has_element?(view, "#skills-archived", "marta")
  end

  test "SK31 lacking a required skill blocks nothing in the web", %{ana: conn, d: d} do
    approve!(d, publish!(d, "1.0.0", "one"), %{level: :required})
    # ana has not installed it, and her agent never asked for it
    assert {:ok, %{version: "1.0.0"}} =
             Install.run(d, "luis", %{area: "projects", name: "review-plans"}, %{
               key: "muse",
               key_id: "k"
             })

    for path <- [
          "/n/estudio",
          "/n/estudio/explore",
          "/n/estudio/contribute",
          "/n/estudio/work",
          "/n/estudio/skills"
        ] do
      assert {:ok, _view, _html} = live(conn, path)
    end
  end

  test "SS1 the panel shows the network skill to whoever is a member, with no area", %{
    ana: conn,
    d: d
  } do
    alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}
    at = DateTime.utc_now()
    {:ok, skill} = Skill.system(%{id: "skill_net", name: "estudio-net", by: "system", at: at})

    {:ok, version} =
      SkillVersion.system_version(%{
        id: "skillv_net",
        skill_id: skill.id,
        version: "1.0.0",
        notes: "Core",
        text: "# Estudio",
        by: "system",
        at: at
      })

    d.uow.in_area(d.scope, skill.area, fn tx ->
      :ok = d.skills.save(tx, skill)
      :ok = d.skills.save_version(tx, version)
    end)

    {:ok, view, _} = live(conn, "/n/estudio/skills")
    assert has_element?(view, ~s(tr[data-skill="estudio-net"]), "1.0.0")
    assert has_element?(view, ~s(tr[data-skill="estudio-net"]), "De toda la red")
    refute has_element?(view, "#skills-catalog", "_network")
  end

  test "SK29 the page is reachable from Explorar", %{ana: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/explore")
    assert has_element?(view, ~s(#also a[href="/n/estudio/skills"]), "Skills")
  end

  test "SK29 nobody is let in without a session", %{conn: conn} do
    assert {:error, {:redirect, _}} = live(conn, "/n/estudio/skills")
  end

  test "SK29 who decides in one area sees decider columns only on its rows, and no claim about the others",
       %{eva: conn, d: d} do
    approve!(d, publish!(d, "1.0.0", "one"), %{level: :required})

    approve!(d, publish!(d, "1.0.0", "rl", %{area: "rules", name: "rule-check", as: "eva"}), %{
      as: "eva"
    })

    {:ok, view, _} = live(conn, "/n/estudio/skills")

    # in `rules` eva decides: a count; in `projects` she is a reader: nothing measured, no claim
    assert has_element?(view, ~s(tr[data-skill="rule-check"]))
    refute has_element?(view, ~s(tr[data-skill="rule-check"] [data-unmeasured]))
    assert has_element?(view, ~s(tr[data-skill="review-plans"] [data-unmeasured]))
    refute has_element?(view, ~s(tr[data-skill="review-plans"]), "Sin fecha límite")
    refute has_element?(view, "#skills-behind", "review-plans")
    assert has_element?(view, "#skills-behind-empty", "en las áreas donde decides")
  end

  test "SK29 a pending version of an archived skill says to reactivate the skill first", %{
    owner: conn,
    d: d
  } do
    approve!(d, publish!(d, "1.0.0", "one"))
    publish!(d, "2.0.0", "two")

    assert {:ok, _} =
             Archive.run(d, "marta", %{
               request_id: unique(),
               area: "projects",
               name: "review-plans"
             })

    {:ok, view, _} = live(conn, "/n/estudio/skills")

    assert has_element?(
             view,
             "#skills-pending [data-archived-pending]",
             "reactívala antes de aprobar"
           )
  end
end
