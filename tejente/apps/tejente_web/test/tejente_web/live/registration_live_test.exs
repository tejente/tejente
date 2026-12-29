defmodule TejenteWeb.RegistrationLiveTest do
  # OR1, OR2, OR4: Settings > Registration of the instance.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.OpenRegistrationHelpers

  alias TejenteWeb.OpenRegistration

  @path "/admin/settings/registration"

  test "OR1 only an instance account gets there, by its tile", %{conn: conn} do
    {person, _} = log_in(build_conn())
    assert {:error, {:redirect, %{to: "/"}}} = live(person, @path)

    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, grid, _} = live(conn, "/admin/settings")
    assert has_element?(grid, ~s(#tile-registration[href="#{@path}"]))
  end

  test "OR2 what is missing is said, and it cannot be opened", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin"])
    put_web(TejenteWeb.Mail, adapter: TejenteWeb.Mail.None, public_url: "http://localhost")
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#registration-missing", "no tiene correo")
    assert has_element?(view, "#registration-missing", "textos legales")

    assert has_element?(
             view,
             ~s(#registration-missing a#publish-legal[href="/admin/settings/legal"])
           )

    assert has_element?(view, "#open-registration[disabled]")

    # the server decides, whatever the button says
    render_click(view, "open")
    assert has_element?(view, "#registration-error")
    assert OpenRegistration.state() == :closed
  end

  test "OR2 it opens after the first publication of the legal texts, not before", %{conn: conn} do
    conditions([:legal])
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#open-registration[disabled]")
    render_click(view, "open")
    assert OpenRegistration.state() == :closed

    publish()
    {:ok, view, _} = live(conn, @path)
    refute has_element?(view, "#publish-legal")
    view |> element("#open-registration") |> render_click()
    assert OpenRegistration.state() == :open
  end

  test "OR1 OR4 it is opened, its limits change and it is closed", %{conn: conn} do
    conditions()
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#registration-networks", "0 de 50")
    view |> element("#open-registration") |> render_click()
    assert OpenRegistration.state() == :open

    good = %{max_networks: "7", invitations_per_day: "3", storage_mb: "40", days: "30"}

    # all four each time, one wrong: the form keeps what was sent, and of two wrong fields the one named
    # depends on the order of the keys in a map
    limits = fn wrong ->
      view |> form("#registration-limits", limits: Map.merge(good, wrong)) |> render_submit()
    end

    assert limits.(%{max_networks: "0"}) =~ "de 1 a 10"
    assert limits.(%{max_networks: "x"}) =~ "de 1 a 10"
    assert limits.(%{storage_mb: "0"}) =~ "de 1 a 1"
    assert limits.(%{days: "-1"}) =~ "de 0 a 3"
    limits.(%{})
    assert has_element?(view, ~s(#limits_days[value="30"]))
    assert OpenRegistration.days() == 30
    assert has_element?(view, ~s(#limits_storage_mb[value="40"]))
    assert has_element?(view, "#registration-networks", "0 de 7")

    # stopped, not closed: what it needs went away
    put_web(TejenteWeb.Mail, adapter: TejenteWeb.Mail.None, public_url: "http://localhost")
    {:ok, stopped, _} = live(conn, @path)
    assert has_element?(stopped, "#registration-state", "falta algo")

    view |> element("#close-registration") |> render_click()
    assert has_element?(view, "#open-registration")
    assert OpenRegistration.state() == :closed
  end

  defp pay(view, values), do: view |> form("#registration-ai", ai: values) |> render_submit()

  defp setting do
    {:ok, registration} =
      Tejente.Networks.Networks.Application.GetRegistration.run(%{actor: root()})

    registration
  end

  test "OR16 who pays, the credit of each network and the cap are changed", %{conn: conn} do
    conditions()
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, html} = live(conn, @path)
    assert html =~ "solo afectan a las redes que se creen después"
    assert html =~ "revisa los textos legales publicados"
    assert has_element?(view, "#ai_payment_visitor_key[checked]")
    assert has_element?(view, ~s(#ai_credit[value="1,00"]))
    assert has_element?(view, ~s(#ai_cap[value="100,00"]))

    pay(view, %{payment: "instance_credit", credit: "2.5", cap: "80"})
    assert has_element?(view, "#ai_payment_instance_credit[checked]")
    assert has_element?(view, ~s(#ai_credit[value="2,50"]))
    assert has_element?(view, ~s(#ai_cap[value="80,00"]))
    assert %{ai_payment: :instance_credit, ai_credit_usd: usd} = setting()
    assert Decimal.equal?(usd, "2.50")
    assert has_element?(view, "#ai-full", "50 redes × 2,50 $ = 125,00 $")
    assert has_element?(view, "#ai-full", "80,00 $")
  end

  test "OR16 an amount is shown as the language writes it and typed with a comma or a point", %{
    conn: conn
  } do
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, @path)

    pay(view, %{payment: "visitor_key", credit: "1,5", cap: "25000"})
    assert has_element?(view, ~s(#ai_credit[value="1,50"]))
    assert has_element?(view, ~s(#ai_cap[value="25000,00"]))

    # what the page shows can be saved again as it is
    pay(view, %{payment: "visitor_key", credit: "1,50", cap: "25000,00"})
    refute has_element?(view, "#registration-error")
    assert %{ai_credit_usd: usd, ai_monthly_cap_usd: cap} = setting()
    assert Decimal.equal?(usd, "1.50")
    assert Decimal.equal?(cap, "25000")

    english = put_req_header(build_conn(), "accept-language", "en")
    {english, _} = log_in(english, ["instance_admin"])
    {:ok, view, _} = live(english, @path)
    assert has_element?(view, ~s(#ai_credit[value="1.50"]))
  end

  test "OR16 the choice of who pays is marked as the one of the sign-up", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#registration-ai fieldset.cj-who-options #ai_payment_visitor_key")
  end

  test "OR16 zero, negative, text or three decimals are refused and nothing is saved", %{
    conn: conn
  } do
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, @path)

    for mode <- ["visitor_key", "instance_credit"],
        {field, value} <- [
          credit: "0",
          credit: "-1",
          credit: "two",
          credit: "1.005",
          credit: "1,000",
          credit: "1.000",
          credit: "1,0.5",
          credit: "1000.01",
          cap: "0",
          cap: "-5",
          cap: "a lot",
          cap: "5.001",
          cap: "100000.01"
        ] do
      pay(view, Map.put(%{payment: mode, credit: "3", cap: "4"}, field, value))
      assert has_element?(view, "#registration-error")
    end

    assert %{ai_payment: :visitor_key, ai_credit_usd: usd, ai_monthly_cap_usd: cap} = setting()
    assert Decimal.equal?(usd, "1.00")
    assert Decimal.equal?(cap, "100.00")
  end

  test "OR16 OR18 the spend of the month, what is left and the notice of a reached cap", %{
    conn: conn
  } do
    open_registration()
    month = Date.utc_today() |> Date.beginning_of_month()

    spend = fn usd ->
      Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
        "INSERT INTO knowledge.ai_credit_months (month, spent_usd, updated_at) VALUES ($1, $2, now()) " <>
          "ON CONFLICT (month) DO UPDATE SET spent_usd = $2",
        [month, Decimal.new(usd)]
      )
    end

    spend.("12.5")
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#ai-spent", "12,50 $")
    assert has_element?(view, "#ai-left", "87,50 $")
    refute has_element?(view, "#ai-cap-reached")

    spend.("100")
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#ai-left", "0,00 $")
    assert has_element?(view, "#ai-cap-reached", "Las llamadas con crédito están paradas")
    refute has_element?(view, "#ai-cap-reached", "registro está cerrado")

    pay(view, %{payment: "instance_credit", credit: "1", cap: "100"})
    assert has_element?(view, "#ai-cap-reached", "registro está cerrado")
    assert has_element?(view, "#registration-state", "límite mensual")
  end
end
