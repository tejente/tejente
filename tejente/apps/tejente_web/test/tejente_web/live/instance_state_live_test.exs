defmodule TejenteWeb.InstanceStateLiveTest do
  # WB21, WB22: the state strip, the notices and the greeting line of the menu of the instance.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.EventBus.Admin
  alias Tejente.Knowledge.Shared.Application.SetAiBudget
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoAiUsageLog, Repo}
  alias Tejente.Networks.Networks.Application.SuspendNetwork
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.McpHelpers

  # the test environment speaks Spanish by default
  setup %{conn: conn} do
    Repo.query!("TRUNCATE knowledge.ai_usage_log, knowledge.ai_budgets RESTART IDENTITY")
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)
    on_exit(fn -> put_mail(mail) end)
    put_mail(adapter: TejenteWeb.Test.MailCapture, notify: self(), public_url: "http://localhost")
    %{conn: put_req_header(conn, "accept-language", "en")}
  end

  defp put_mail(nil), do: Application.delete_env(:tejente_web, TejenteWeb.Mail)
  defp put_mail(value), do: Application.put_env(:tejente_web, TejenteWeb.Mail, value)

  defp menu(conn) do
    {:ok, view, _} = live(conn, "/admin")
    view
  end

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  defp network(id, admin?) do
    McpHelpers.create_network(id, [])
    if admin?, do: add_admin(id)
    id
  end

  defp add_admin(id),
    do: McpHelpers.add_member(id, TejenteWeb.Test.AuthHelpers.create_user(), "ana", [], true)

  defp budget(network, spent) do
    %{actor: actor} = create_user(["instance_admin"])

    {:ok, _} =
      SetAiBudget.run(%{actor: actor, network: network, monthly_limit: 100, alert_at: 0.8})

    spend(network, spent)
  end

  defp spend(network, cost) do
    :ok =
      EctoAiUsageLog.record(Scope.new(network), %{
        at: DateTime.utc_now(),
        kind: "chat",
        operation: "extract-claims/3",
        model: "anthropic/claude-haiku-5.5",
        prompt_tokens: 1,
        completion_tokens: 1,
        total_tokens: 2,
        cached_tokens: 0,
        cost: Decimal.new(cost),
        cost_source: "provider",
        status: "ok",
        actor_id: "ana"
      })
  end

  # `count` deliveries of the networks outbox as they are left when they give up
  defp kill_deliveries(count) do
    outbox = Tejente.Networks.Shared.Infrastructure.Outbox
    %{repo: repo, prefix: prefix} = outbox.config()

    %{rows: rows} =
      repo.query!(
        """
        UPDATE #{prefix}.event_deliveries SET status = 'dead'
         WHERE id IN (SELECT id FROM #{prefix}.event_deliveries ORDER BY id LIMIT $1)
        RETURNING id
        """,
        [count]
      )

    {outbox, Enum.map(rows, &hd/1)}
  end

  test "WB21 the strip: version and commit, networks, mail and events", %{conn: conn} do
    build = Application.get_env(:tejente_web, :build)
    on_exit(fn -> Application.put_env(:tejente_web, :build, build || []) end)
    Application.put_env(:tejente_web, :build, commit: "a41c9e0123456789")

    network("uno", true)
    network("dos", true)
    network("tres", true)
    {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: "tres"})

    {conn, _} = log_in(conn, ["admin"])
    view = menu(conn)

    assert text(view, "#state-version") ==
             "Version #{TejenteWeb.BuildInfo.info().full} · a41c9e0"

    assert text(view, "#state-networks") == "Networks 2 in use · 1 suspended"
    assert text(view, "#state-mail") == "Mail ✓ configured"
    assert text(view, "#state-events") == "Events ✓ on time"

    put_mail(nil)
    kill_deliveries(2)
    view = menu(conn)
    assert text(view, "#state-mail") == "Mail ! not configured"
    assert text(view, "#state-events") == "Events × 2 failed"
  end

  test "WB21 each cell only with the permission of its tile, the version always", %{conn: conn} do
    cells = ~w(version networks mail events)

    shown = fn view -> Enum.filter(cells, &has_element?(view, "#instance-state #state-#{&1}")) end

    for {roles, expected} <- [
          {["instance_admin"], ~w(version networks mail)},
          {["operator"], ~w(version events)},
          {["admin"], cells}
        ] do
      {conn, _} = log_in(conn, roles)
      assert shown.(menu(conn)) == expected, inspect(roles)
    end

    only_costs()
    {conn, _} = log_in(conn, ["costs_reader"])
    view = menu(conn)
    assert shown.(view) == ~w(version)
    assert has_element?(view, "#tile-ai-costs .cj-note")
    refute has_element?(view, "#tile-networks")
    refute has_element?(view, "#tile-system")
  end

  # a role of the test with nothing but the AI costs
  defp only_costs do
    config = Application.get_env(:tejente_accounts, Tejente.Accounts.Authorization)

    on_exit(fn ->
      Application.put_env(:tejente_accounts, Tejente.Accounts.Authorization, config)
    end)

    Application.put_env(
      :tejente_accounts,
      Tejente.Accounts.Authorization,
      Keyword.update!(config, :roles, &Map.put(&1, "costs_reader", ["knowledge.ai_cost.read"]))
    )
  end

  test "WB22 networks without an administrator, until they have one", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin"])
    network("uno", true)

    view = menu(conn)
    assert text(view, "#tile-networks .cj-note") == "✓ all have an administrator"
    refute has_element?(view, "#tile-networks.cj-tile-warn")

    network("dos", false)
    view = menu(conn)
    assert text(view, "#tile-networks .cj-note") == "! 1 network without an administrator"
    assert has_element?(view, "#tile-networks.cj-tile-warn")

    network("tres", false)

    assert text(menu(conn), "#tile-networks .cj-note") ==
             "! 2 networks without an administrator"

    add_admin("dos")
    add_admin("tres")
    assert text(menu(conn), "#tile-networks .cj-note") == "✓ all have an administrator"
  end

  test "WB22 a suspended network without an administrator says nothing", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin"])
    network("uno", false)
    {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: "uno"})

    assert text(menu(conn), "#tile-networks .cj-note") == "✓ all have an administrator"
  end

  test "WB22 budgets: in warning, over, how many more, and back under", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin"])
    for id <- ~w(uno dos tres), do: network(id, true)

    assert text(menu(conn), "#tile-ai-costs .cj-note") == "✓ all within budget"

    budget("uno", "82")
    view = menu(conn)
    assert text(view, "#tile-ai-costs .cj-note") == "! uno at 82% of its budget"
    assert has_element?(view, "#tile-ai-costs.cj-tile-warn")

    budget("dos", "86")

    assert text(menu(conn), "#tile-ai-costs .cj-note") ==
             "! dos at 86% of its budget and 1 more"

    # over wins, and «more» counts those over too
    budget("tres", "120")
    view = menu(conn)
    assert text(view, "#tile-ai-costs .cj-note") == "× tres over its budget"
    assert has_element?(view, "#tile-ai-costs.cj-tile-bad")

    spend("uno", "50")

    assert text(menu(conn), "#tile-ai-costs .cj-note") ==
             "× uno over its budget and 1 more"

    for id <- ~w(uno dos tres) do
      %{actor: actor} = create_user(["instance_admin"])

      {:ok, _} =
        SetAiBudget.run(%{actor: actor, network: id, monthly_limit: 1000, alert_at: 0.8})
    end

    assert text(menu(conn), "#tile-ai-costs .cj-note") == "✓ all within budget"
  end

  test "WB22 failed events, until they are retried or discarded", %{conn: conn} do
    {conn, _} = log_in(conn, ["admin"])
    network("uno", true)
    network("dos", true)
    assert text(menu(conn), "#tile-outbox .cj-note") == "✓ on time"

    {outbox, [first, second]} = kill_deliveries(2)
    view = menu(conn)
    assert text(view, "#tile-outbox .cj-note") == "× 2 failed"
    assert has_element?(view, "#tile-outbox.cj-tile-bad")

    :ok = Admin.retry(outbox, first)
    :ok = Admin.discard(outbox, second)
    assert text(menu(conn), "#tile-outbox .cj-note") == "✓ on time"
  end

  test "WB22 the greeting line counts the notices, or says all is in order", %{conn: conn} do
    {conn, _} = log_in(conn, ["admin"])
    network("uno", true)
    assert text(menu(conn), "#instance-summary") == "All in order."

    network("dos", false)

    assert text(menu(conn), "#instance-summary") ==
             "There is 1 notice: a network without an administrator."

    budget("uno", "90")
    kill_deliveries(2)

    assert text(menu(conn), "#instance-summary") ==
             "There are 3 notices: a network without an administrator, a budget nearly spent and 2 events that were not delivered."
  end

  test "WB22 the notices are in Spanish too", %{conn: conn} do
    {conn, _} = log_in(conn, ["admin"])
    conn = delete_req_header(conn, "accept-language")
    network("uno", false)
    budget("uno", "90")
    kill_deliveries(1)
    view = menu(conn)

    assert text(view, "#instance-summary") ==
             "Hay 3 avisos: una red sin administrador, un presupuesto casi agotado y un evento que no se entregó."

    assert text(view, "#tile-networks .cj-note") == "! 1 red sin administrador"
    assert text(view, "#tile-ai-costs .cj-note") == "! uno al 90 % de su presupuesto"
    assert text(view, "#tile-outbox .cj-note") == "× 1 fallido"
    assert text(view, "#state-networks") == "Redes 1 en uso · 0 suspendidas"
  end
end
