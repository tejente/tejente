defmodule TejenteWeb.Mcp.RoleExpiryTest do
  # SPRINT-030: expiry, assignment history and admin locks through MCP, on networks of simulation created
  # by the test, with a controlled clock for the networks context.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Networks.Memberships.Application.ExpireRoles
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Mail

  defmodule ControlledClock do
    @moduledoc false
    @behaviour Tejente.Shared.Clock
    @key {__MODULE__, :now}

    @impl true
    def utc_now, do: :persistent_term.get(@key)

    def set(%DateTime{microsecond: {usec, _}} = now),
      do: :persistent_term.put(@key, %{now | microsecond: {usec, 6}})

    def clear, do: :persistent_term.erase(@key)
  end

  @admin ~w(
    networks.member.read
    knowledge.area.read
    knowledge.claim.read
    knowledge.claim.propose
    networks.area.manage
    networks.member.manage
    networks.role.read
    networks.role.write
  )

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{"id" => "finance", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{"id" => "people", "owner" => "role:partner", "policy" => %{"level" => "open"}}
  ]

  @now ~U[2026-12-18 10:00:00Z]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    original = Application.get_env(:tejente_networks, Tejente.Networks.Networks)
    ControlledClock.set(@now)

    Application.put_env(
      :tejente_networks,
      Tejente.Networks.Networks,
      Keyword.put(original, :clock, ControlledClock)
    )

    on_exit(fn ->
      ControlledClock.clear()
      Application.put_env(:tejente_networks, Tejente.Networks.Networks, original)
    end)

    network = create_network(unique("cad"), @areas)

    tokens = %{
      "admin" => member(network, "root", :person, [], @admin, true),
      "luis" => member(network, "luis", :person, []),
      "eva" => member(network, "eva", :person, [])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, network: network, tokens: tokens, port: port}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp iso6(%DateTime{microsecond: {usec, _}} = at),
    do: DateTime.to_iso8601(%{at | microsecond: {usec, 6}})

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = result
    {code, message}
  end

  # Makes every area visible only to owners and role cells (discoverable is invisible for everyone else).
  defp restrict(call) do
    ok(
      call.("admin", "role", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => "role:external-collaborator",
        "set" =>
          for(
            area <- ~w(projects finance people),
            do: %{"area" => area, "visibility" => "discoverable"}
          )
      })
    )
  end

  # the areas `who` reads: since SPRINT-032 a `discoverable` area it cannot read is listed as a door
  # (`visibility: "discoverable"`, DS7), which is not a read
  defp seen(call, who) do
    call.(who, "list_areas", %{})
    |> ok()
    |> Map.fetch!("areas")
    |> Enum.reject(&(&1["visibility"] == "discoverable"))
    |> Enum.map(& &1["id"])
    |> Enum.sort()
  end

  defp create_consultor(call) do
    ok(
      call.("admin", "role", %{
        "action" => "create",
        "requestId" => unique("req"),
        "name" => "Consultor",
        "matrix" => [%{"area" => "projects", "level" => "read"}]
      })
    )["id"]
  end

  test "grant with until works; past or malformed until is refused; access stops at until before the sweep; history closes expired",
       %{call: call, network: network} do
    restrict(call)
    role = create_consultor(call)
    assert role == "role:consultor"

    # malformed until: refused by the edge, naming the field and the expected format
    {code, message} =
      refused(
        call.("admin", "role", %{
          "action" => "assign",
          "actorId" => "luis",
          "roles" => [role],
          "until" => "next month",
          "reason" => "Consultancy"
        })
      )

    assert code == "invalid_input"
    assert message =~ "until" and message =~ "ISO 8601 date-time"

    # past until: refused by the use case with the field and the way out
    past = DateTime.add(@now, -3600, :second) |> DateTime.to_iso8601()

    {code, message} =
      refused(
        call.("admin", "role", %{
          "action" => "assign",
          "actorId" => "luis",
          "roles" => [role],
          "until" => past,
          "reason" => "Consultancy"
        })
      )

    assert code == "invalid_until"
    assert message =~ "until" and message =~ "future" and message =~ "Leave it out"

    # a future until works and the role is in force
    until = DateTime.add(@now, 86_400, :second)

    assert %{"actorId" => "luis", "roles" => ["role:consultor"]} =
             ok(
               call.("admin", "role", %{
                 "action" => "assign",
                 "actorId" => "luis",
                 "roles" => [role],
                 "until" => DateTime.to_iso8601(until),
                 "reason" => "Consultancy for three months",
                 "requestId" => "req-grant-until"
               })
             )

    assert seen(call, "luis") == ["projects"]

    # role get gives the holder with the end date and the assignment history with who, why and until when
    card = ok(call.("admin", "role", %{"action" => "get", "id" => role}))
    assert [%{"actorId" => "luis", "until" => holder_until}] = card["holders"]
    assert holder_until == DateTime.to_iso8601(until)

    assert [
             %{
               "action" => "granted",
               "actorId" => "luis",
               "roleId" => "role:consultor",
               "by" => "root",
               "reason" => "Consultancy for three months",
               "until" => granted_until
             }
           ] = card["assignments"]

    assert granted_until == iso6(until)

    # the same requestId twice writes nothing twice
    assert %{"roles" => ["role:consultor"]} =
             ok(
               call.("admin", "role", %{
                 "action" => "assign",
                 "actorId" => "luis",
                 "roles" => [role],
                 "until" => DateTime.to_iso8601(until),
                 "reason" => "Consultancy for three months",
                 "requestId" => "req-grant-until"
               })
             )

    # advance the controlled clock past until; the expiry sweep has NOT run
    ControlledClock.set(DateTime.add(until, 60, :second))
    assert seen(call, "luis") == []

    listed = ok(call.("admin", "member", %{"action" => "list"}))
    refute Enum.any?(listed["history"], &(&1["action"] == "expired"))

    # the sweep closes the history as expired and publishes role.expired (ids only)
    assert {:ok, [%{actor_id: "luis", role_id: "role:consultor"}]} =
             ExpireRoles.run(%{network: network})

    listed = ok(call.("admin", "member", %{"action" => "list"}))

    assert %{
             "actorId" => "luis",
             "roleId" => "role:consultor",
             "action" => "expired",
             "by" => "system",
             "reason" => "Consultancy for three months",
             "until" => expired_until
           } = Enum.find(listed["history"], &(&1["action"] == "expired"))

    assert expired_until == iso6(until)

    card = ok(call.("admin", "role", %{"action" => "get", "id" => role}))
    assert card["holders"] == []
    assert Enum.map(card["assignments"], & &1["action"]) == ["expired", "granted"]

    %{rows: [[payload]]} =
      Repo.query!(
        "SELECT payload::text FROM networks.domain_events WHERE name = 'networks.role.expired.v1' AND aggregate_id = $1 ORDER BY position DESC LIMIT 1",
        [network]
      )

    assert Jason.decode!(payload) == %{
             "network_id" => network,
             "role_id" => "role:consultor",
             "actor_id" => "luis"
           }
  end

  test "revoke records who, why and until; member list returns the history", %{call: call} do
    role = create_consultor(call)
    until = DateTime.add(@now, 30 * 86_400, :second)

    ok(
      call.("admin", "role", %{
        "action" => "assign",
        "actorId" => "luis",
        "roles" => [role],
        "until" => DateTime.to_iso8601(until),
        "reason" => "Project audit",
        "requestId" => "req-a"
      })
    )

    assert %{"roles" => []} =
             ok(
               call.("admin", "role", %{
                 "action" => "unassign",
                 "actorId" => "luis",
                 "roles" => [role],
                 "reason" => "Audit finished",
                 "requestId" => "req-r"
               })
             )

    listed = ok(call.("admin", "member", %{"action" => "list"}))

    assert [
             %{
               "action" => "revoked",
               "actorId" => "luis",
               "roleId" => "role:consultor",
               "by" => "root",
               "reason" => "Audit finished",
               "until" => revoked_until,
               "at" => at
             },
             %{
               "action" => "granted",
               "actorId" => "luis",
               "roleId" => "role:consultor",
               "by" => "root",
               "reason" => "Project audit"
             }
           ] = listed["history"]

    assert revoked_until == iso6(until)
    assert is_binary(at)
  end

  test "admin locks: reason required, last admin, self-removal, archive refused and the event has ids only",
       %{call: call, network: network} do
    # granting role:admin without reason is refused naming reason and role:admin
    {code, message} =
      refused(
        call.("admin", "role", %{
          "action" => "assign",
          "actorId" => "root",
          "roles" => ["role:admin"]
        })
      )

    assert code == "invalid_reason"
    assert message =~ "reason" and message =~ "role:admin" and message =~ "required"

    # a scheduled end for the only role:admin is refused at grant time
    until = DateTime.add(@now, 30 * 86_400, :second)

    {code, message} =
      refused(
        call.("admin", "role", %{
          "action" => "assign",
          "actorId" => "luis",
          "roles" => ["role:admin"],
          "reason" => "Temporary boss",
          "until" => DateTime.to_iso8601(until)
        })
      )

    assert code == "last_admin"
    assert message =~ "end date" and message =~ "until"

    # granting admin with a reason works and leaves the event (ids only) and the history with who and why
    assert %{error?: false} =
             call.("admin", "role", %{
               "action" => "assign",
               "actorId" => "root",
               "roles" => ["role:admin"],
               "reason" => "Board owner"
             })

    %{rows: [[payload]]} =
      Repo.query!(
        "SELECT payload::text FROM networks.domain_events WHERE name = 'networks.role.granted.v1' AND aggregate_id = $1 ORDER BY position DESC LIMIT 1",
        [network]
      )

    assert Jason.decode!(payload) == %{
             "network_id" => network,
             "role_id" => "role:admin",
             "actor_id" => "root",
             "by" => "root"
           }

    listed = ok(call.("admin", "member", %{"action" => "list"}))

    assert %{
             "roleId" => "role:admin",
             "action" => "granted",
             "by" => "root",
             "reason" => "Board owner"
           } =
             Enum.find(
               listed["history"],
               &(&1["roleId"] == "role:admin" and &1["action"] == "granted")
             )

    # an admin cannot take role:admin away from themselves being the only one
    {code, message} =
      refused(
        call.("admin", "role", %{
          "action" => "unassign",
          "actorId" => "root",
          "roles" => ["role:admin"],
          "reason" => "Stepping down"
        })
      )

    assert code == "last_admin"
    assert message =~ "yourself" and message =~ "another"

    # with another permanent admin, stepping down is allowed
    assert %{error?: false} =
             call.("admin", "role", %{
               "action" => "assign",
               "actorId" => "luis",
               "roles" => ["role:admin"],
               "reason" => "Second owner"
             })

    assert %{"roles" => []} =
             ok(
               call.("admin", "role", %{
                 "action" => "unassign",
                 "actorId" => "root",
                 "roles" => ["role:admin"],
                 "reason" => "Stepping down"
               })
             )

    # luis is now the last admin: nobody revokes his role:admin
    {code, message} =
      refused(
        call.("admin", "role", %{
          "action" => "unassign",
          "actorId" => "luis",
          "roles" => ["role:admin"],
          "reason" => "No more admins"
        })
      )

    assert code == "last_admin"
    assert message =~ "without an active admin"

    # the admin role is never archived
    {code, message} =
      refused(
        call.("admin", "role", %{
          "action" => "archive",
          "id" => "role:admin",
          "reason" => "No longer needed"
        })
      )

    assert code == "admin_role_protected"
    assert message =~ "admin role" and message =~ "role:admin"
  end

  test "expiring a role notifies the member by e-mail through the outbox subscriber", %{
    call: call,
    network: network
  } do
    previous = Application.get_env(:tejente_web, Mail)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, Mail, previous),
        else: Application.delete_env(:tejente_web, Mail)
    end)

    test = self()

    Application.put_env(:tejente_web, Mail,
      adapter: Mail.Resend,
      api_key: "re_k",
      from: "Red <red@estudio.es>",
      public_url: "https://red.estudio.es",
      post: fn _url, _headers, body ->
        send(test, {:mail, JSON.decode!(body)})
        {:ok, 200, "{}"}
      end
    )

    restrict(call)
    role = create_consultor(call)
    until = DateTime.add(@now, 2 * 86_400, :second)

    ok(
      call.("admin", "role", %{
        "action" => "assign",
        "actorId" => "luis",
        "roles" => [role],
        "until" => DateTime.to_iso8601(until),
        "reason" => "Consultancy"
      })
    )

    user_id = user_id_of(network, "luis")
    {:ok, %{^user_id => email}} = FindEmails.run(%{actor: Actor.system(), user_ids: [user_id]})

    ControlledClock.set(DateTime.add(until, 60, :second))

    assert {:ok, [%{actor_id: "luis", role_id: "role:consultor"}]} =
             ExpireRoles.run(%{network: network})

    # the networks outbox consumer delivers the notice to the member
    TejenteWeb.Test.drain_all()

    assert_received {:mail,
                     %{
                       "to" => [^email],
                       "subject" => subject,
                       "text" => text,
                       "html" => html
                     }}

    assert subject =~ "role:consultor" and subject =~ network
    assert text =~ "role:consultor" and text =~ network
    assert html =~ "role:consultor" and html =~ network
  end

  test "update adding role:admin needs a reason and records it in the history", %{call: call} do
    {code, message} =
      refused(
        call.("admin", "member", %{
          "action" => "update",
          "actorId" => "luis",
          "roles" => ["role:admin"]
        })
      )

    assert code == "invalid_reason"
    assert message =~ "reason" and message =~ "role:admin" and message =~ "role assign"

    listed = ok(call.("admin", "member", %{"action" => "list"}))
    assert %{"roles" => []} = Enum.find(listed["members"], &(&1["actorId"] == "luis"))
    refute Enum.any?(listed["history"], &(&1["actorId"] == "luis"))

    assert %{"roles" => ["role:admin"]} =
             ok(
               call.("admin", "member", %{
                 "action" => "update",
                 "actorId" => "luis",
                 "roles" => ["role:admin"],
                 "reason" => "Board member"
               })
             )

    listed = ok(call.("admin", "member", %{"action" => "list"}))

    assert %{
             "actorId" => "luis",
             "roleId" => "role:admin",
             "action" => "granted",
             "by" => "root",
             "reason" => "Board member"
           } =
             Enum.find(
               listed["history"],
               &(&1["actorId"] == "luis" and &1["roleId"] == "role:admin")
             )

    card = ok(call.("admin", "role", %{"action" => "get", "id" => "role:admin"}))
    assert Enum.any?(card["holders"], &(&1["actorId"] == "luis"))
  end

  test "help and hints explain until, reason, history and the admin locks", %{call: call} do
    body = ok(call.("admin", "help", %{"tool" => "role", "action" => "assign"}))
    text = JSON.encode!(body)
    assert text =~ "until"
    assert text =~ "reason"
    assert text =~ "role:admin"

    list = ok(call.("admin", "help", %{"tool" => "member", "action" => "list"}))
    assert JSON.encode!(list) =~ "assignment history"

    {_code, message} = refused(call.("admin", "role", %{"action" => "assign"}))
    assert message =~ "actorId"

    {_code, message} =
      refused(call.("admin", "role", %{"action" => "assign", "actorId" => "luis"}))

    assert message =~ "roles"
  end
end
