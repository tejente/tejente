defmodule TejenteWeb.NetworkExpiryTest do
  # OR12–OR15: a network born from open registration ends, told by mail and on its screens, and takes its account.
  # Real connections: `networks` and `accounts` lock the same account, and two sandboxed repos would wait for each
  # other.
  use ExUnit.Case, async: false

  use TejenteWeb, :verified_routes

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import TejenteWeb.Test.AuthHelpers, only: [log_in: 1, log_in: 2]

  import TejenteWeb.Test.OpenRegistrationHelpers

  alias Tejente.Accounts.Users.Application.{FindUserIdByEmail, GrantRole}
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault
  alias Tejente.Networks.Networks.Application.{ExpireNetworks, OpenNetwork}
  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoExpiryRepository, as: Expiries
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test
  alias TejenteWeb.Test.{McpHelpers, OAuthFlow}

  @endpoint TejenteWeb.Endpoint
  @day 86_400

  setup_all do: McpHelpers.real_connections()

  setup do
    open_registration(%{days: 30})
    email = "#{McpHelpers.unique("ana")}@estudio.example"

    on_exit(fn ->
      for table <- ~w(registration network_expiries),
          do: Repo.query!("DELETE FROM networks.#{table}")
    end)

    conn = put_req_header(build_conn(), "x-forwarded-for", McpHelpers.unique("ip"))
    %{conn: conn, email: email}
  end

  # a person who registered and created their network
  defp born(conn, email) do
    conn = conn |> account(email) |> recycle()
    network(conn, McpHelpers.unique("Estudio"))
    user = user_id(email)
    [[id]] = Repo.query!("SELECT id FROM networks.networks WHERE opened_by = $1", [user]).rows
    flush()
    {conn, id}
  end

  defp flush do
    receive do
      {:mail, _} -> flush()
    after
      0 -> :ok
    end
  end

  defp user_id(email) do
    case FindUserIdByEmail.run(%{actor: Actor.system(), email: email}) do
      {:ok, id} -> id
      _ -> nil
    end
  end

  # as if `seconds` were left, with the notices as they are
  defp left(id, seconds, changes \\ %{}) do
    now = DateTime.utc_now()
    expiry = %{Expiries.get(id) | expires_at: DateTime.add(now, seconds)}
    :ok = Expiries.save(Map.merge(%{expiry | set_at: DateTime.add(now, -30 * @day)}, changes))
  end

  defp over(id), do: left(id, -60, %{day_notice_at: DateTime.add(DateTime.utc_now(), -@day - 60)})

  defp sweep do
    {:ok, done} = ExpireNetworks.run(%{})
    assert done.failed == []
    done
  end

  defp status(id) do
    [[status]] = Repo.query!("SELECT status FROM networks.networks WHERE id = $1", [id]).rows
    status
  end

  test "OR12 step 1 says how long the network lasts, and nothing when it does not end", %{
    conn: conn
  } do
    html = conn |> get("/sign-up") |> html_response(200)
    assert html =~ "La red dura 30 días"
    assert html =~ "tu cuenta también"
    {:ok, _} = change(%{days: 0})
    refute conn |> get("/sign-up") |> html_response(200) =~ "sign-up-days"
  end

  test "OR13 its administrators are told by mail and on every screen, and nobody else", %{
    conn: conn,
    email: email
  } do
    {conn, id} = born(conn, email)
    {luis, luis_user} = log_in(build_conn())
    McpHelpers.add_member(id, luis_user, "luis", [])

    {:ok, view, _} = live(conn, "/n/#{id}/today")
    refute has_element?(view, "#network-ends")
    left(id, 5 * @day)
    assert sweep().notified == [id]
    # the open screen shows it at once
    assert has_element?(view, "#network-ends", "No se puede deshacer")

    assert has_element?(
             view,
             "#network-ends a[href='/n/#{id}/settings/export']",
             "Exporta tu red"
           )

    assert_received {:mail, %{to: ^email} = mail}
    day = TejenteWeb.Format.date(Expiries.get(id).expires_at, "es")
    assert mail.subject =~ day
    assert mail.text =~ "» se borrará el #{day}"
    assert mail.text =~ "No se puede deshacer"
    # NX16: and where to take it out before that day
    assert mail.text =~ "exporta tu red"
    assert mail.text =~ "/n/#{id}/settings/export"
    refute_received {:mail, _}

    {:ok, other, _} = live(luis, "/n/#{id}/today")
    refute has_element?(other, "#network-ends")

    assert sweep().notified == []
  end

  test "OR14 OR15 on its date everything of it goes: rows, files, key and account", %{
    conn: conn,
    email: email
  } do
    dir = McpHelpers.use_disk_vault()
    vault = Application.get_env(:tejente_knowledge, :vault)
    Application.put_env(:tejente_knowledge, :vault, DiskVault)

    on_exit(fn ->
      if vault,
        do: Application.put_env(:tejente_knowledge, :vault, vault),
        else: Application.delete_env(:tejente_knowledge, :vault)
    end)

    {conn, id} = born(conn, email)

    {:ok, _} =
      DiskVault.put(Scope.new(id), "a file", %{
        name: "a.txt",
        media_type: "text/plain",
        area: "building",
        visibility: "internal",
        retain_until: nil
      })

    assert File.exists?(Path.join(dir, id))
    user = user_id(email)
    OAuthFlow.pilot([id])
    token = OAuthFlow.connect(email, id, "read")["access_token"]
    assert %Boruta.Oauth.Token{} = Boruta.AccessTokensAdapter.get_by(value: token)
    over(id)
    assert sweep().deleted == [id]
    Test.drain_all()

    assert status(id) == "deleted"
    # not even in the memory of the OAuth server
    assert Boruta.AccessTokensAdapter.get_by(value: token) == nil

    assert [[0]] =
             Repo.query!("SELECT count(*) FROM public.oauth_tokens WHERE sub = $1", [user]).rows

    refute File.exists?(Path.join(dir, id))

    for table <- ~w(memberships ai_keys settings network_expiries),
        do:
          assert(
            [[0]] =
              Repo.query!("SELECT count(*) FROM networks.#{table} WHERE network_id = $1", [id]).rows
          )

    assert user_id(email) == nil
    assert conn |> get("/networks") |> redirected_to() == "/log-in"

    # only ids in what was published
    for context <- ~w(networks accounts) do
      %{rows: rows} = Repo.query!("SELECT payload::text FROM #{context}.domain_events")
      refute inspect(rows) =~ email
    end

    # and the same person starts again
    again = put_req_header(build_conn(), "x-forwarded-for", McpHelpers.unique("ip"))
    assert again |> account(email) |> redirected_to() == "/sign-up/network"
    refute user_id(email) == user
  end

  test "OR15 the account stays while it is in another network, suspended or not, or is of the instance",
       %{conn: conn, email: email} do
    {_conn, id} = born(conn, email)
    user = user_id(email)
    other = McpHelpers.create_network(McpHelpers.unique("otra"))
    McpHelpers.add_member(other, %{id: user}, "ana", [])
    Repo.query!("UPDATE networks.networks SET status = 'suspended' WHERE id = $1", [other])
    over(id)
    assert sweep().deleted == [id]
    Test.drain_all()
    assert user_id(email) == user

    # one who no longer belongs to any network and runs the instance now
    Repo.query!("DELETE FROM networks.memberships WHERE user_id = $1", [user])
    :ok = GrantRole.run(%{user_id: user, role: "instance_admin", actor: Actor.system()})

    event = %Tejente.NetworksContracts.NetworkExpired{network_id: id, opened_by: user}
    assert :ok = Tejente.Accounts.Users.Infrastructure.NetworkExpiredSubscriber.handle(event)
    assert user_id(email) == user
  end

  test "OR14 if no mail goes out nothing is deleted, and the instance sees it", %{
    conn: conn,
    email: email
  } do
    {_conn, id} = born(conn, email)
    left(id, -60)
    put_web(TejenteWeb.Mail, adapter: TejenteWeb.Mail.None, public_url: "http://localhost")
    assert sweep().waiting == [id]
    assert status(id) == "active"

    {root, _} = log_in(build_conn(), ["instance_admin"])
    {:ok, view, _} = live(root, "/admin/networks")
    assert has_element?(view, "#expiry-#{id}", "No se ha podido avisar")
  end

  test "OR12 the instance sees the date, changes it and removes it; not that of its own networks",
       %{conn: conn, email: email} do
    {conn, id} = born(conn, email)
    own = McpHelpers.create_network(McpHelpers.unique("propia"))
    left(id, 3 * @day)
    {:ok, screen, _} = live(conn, "/n/#{id}/today")
    assert has_element?(screen, "#network-ends")

    {root, _} = log_in(build_conn(), ["instance_admin"])
    {:ok, view, _} = live(root, "/admin/networks")
    assert has_element?(view, "#expiry-#{id}", "Se borra el")
    refute has_element?(view, "#date-#{own}")

    view |> element("#date-#{id}") |> render_click()
    set = fn date -> view |> form("#date-form", expiry: %{date: date}) |> render_submit() end
    assert set.(Date.to_iso8601(Date.utc_today())) =~ "posterior a hoy"
    assert set.("") =~ "posterior a hoy"
    day = Date.add(Date.utc_today(), 60)
    set.(Date.to_iso8601(day))
    refute has_element?(view, "#date-form")
    assert has_element?(view, "#expiry-#{id}", TejenteWeb.Format.date(day, "es"))
    refute has_element?(screen, "#network-ends")

    view |> element("#no-date-#{id}") |> render_click()
    refute has_element?(view, "#expiry-#{id}")
    assert has_element?(view, "#date-#{id}", "Ponerle un fin")
    assert Expiries.get(id) == nil

    # the button is not what stops it
    render_click(view, "ask_date", %{"id" => own})
    assert set.(Date.to_iso8601(day)) =~ "No se ha podido"
    assert Expiries.get(own) == nil
  end

  test "OR12 whoever creates a network cannot give or take its date", %{conn: conn, email: email} do
    {_conn, id} = born(conn, email)
    actor = Actor.user(user_id(email), [])

    assert {:error, {:forbidden, _}} =
             Tejente.Networks.Networks.Application.SetExpiry.run(%{
               actor: actor,
               id: id,
               expires_at: nil
             })

    assert {:error, :already_has_network} = OpenNetwork.available(%{actor: actor})
  end
end
