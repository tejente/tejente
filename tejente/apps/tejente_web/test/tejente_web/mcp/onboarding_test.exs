defmodule TejenteWeb.Mcp.OnboardingTest do
  @moduledoc "OG1–OG10 (SPRINT-135, ADR-130): the agent leads a new network to its first useful answer, over MCP."
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Knowledge.Onboarding.Application.Guides
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoNetworkData, NetworkStatusSubscriber, Sql}
  alias Tejente.Networks.Networks.Application.{CreateNetwork, DeleteNetwork, SuspendNetwork}
  alias Tejente.NetworksContracts.{NetworkDeleted, NetworkSuspended}
  alias Tejente.Shared.Actor
  alias TejenteWeb.ApiKeyProfiles
  alias TejenteWeb.Test.AuthHelpers

  @networks Tejente.Networks.Shared.Infrastructure.Repo
  @knowledge Tejente.Knowledge.Shared.Infrastructure.Repo

  @question "Who signs the site visit reports?"
  @criterion "Site visit reports are signed by the architect who made the visit."

  setup_all do
    real_connections()
    start_server()
  end

  # a network born as the screens make them (ON41), its administrator with the key of `read write decide`
  setup %{port: port} do
    network = unique("onboarding")

    {:ok, _} =
      CreateNetwork.run(%{
        actor: Actor.system(),
        id: network,
        name: network,
        first_area: "Criteria with no area of their own yet."
      })

    boss = person(network, "boss", ["role:admin"], true)
    call = fn token, tool, args -> call(port, token, network, tool, args) end
    {:ok, network: network, boss: boss, call: call}
  end

  # one agent of a new person: the capabilities of the OAuth scopes `read write decide`, none on areas
  defp person(network, actor, roles \\ [], admin \\ false, permissions \\ nil) do
    user = AuthHelpers.create_user()
    seed_roles(network, roles)
    add_member(network, user, actor, roles, admin)
    %{user: user, token: key(network, user, permissions)}
  end

  defp key(network, user, permissions \\ nil) do
    {:ok, %{token: token}} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: unique("agent"),
        permissions: permissions || ApiKeyProfiles.for_scopes(~w(read write decide)),
        network: network,
        actor: user.actor
      })

    token
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp whoami(call, token), do: ok(call.(token, "whoami", %{}))
  defp onboarding(call, token, action), do: call.(token, "onboarding", %{"action" => action})
  defp next(call, token), do: whoami(call, token)["onboarding"]["next"]

  defp ask(call, token), do: ok(call.(token, "search", %{"question" => @question}))

  defp publish(call, token) do
    args = %{
      "requestId" => unique("req"),
      "type" => "new",
      "area" => "general",
      "text" => @criterion,
      "source" => %{"location" => "what the person said", "excerpt" => @criterion}
    }

    %{"claimId" => id} = proposed = ok(call.(token, "propose", args))

    if proposed["status"] == "queued" do
      ok(
        call.(token, "decide", %{
          "requestId" => unique("req"),
          "ids" => [id],
          "action" => "approve"
        })
      )
    end

    id
  end

  # what `networks` stored when the network was created and when the membership was made
  defp age_network(network, days),
    do:
      @networks.query!(
        "UPDATE networks.networks SET inserted_at = now() - make_interval(days => $2) WHERE id = $1",
        [network, days]
      )

  defp age_member(network, actor, days),
    do:
      @networks.query!(
        "UPDATE networks.memberships SET joined_at = now() - make_interval(days => $2) " <>
          "WHERE network_id = $1 AND actor_id = $3",
        [network, days, actor]
      )

  defp forget_joining(network, actor),
    do:
      @networks.query!(
        "UPDATE networks.memberships SET joined_at = NULL WHERE network_id = $1 AND actor_id = $2",
        [network, actor]
      )

  defp choices(network),
    do:
      Sql.rows(
        "SELECT actor FROM knowledge.onboarding_choices WHERE network_id = $1 ORDER BY actor",
        [network]
      )

  # the SQL of the queries `fun` makes against the log of searches, in any process
  defp log_reads(fun) do
    test = self()
    id = unique("queries")

    :telemetry.attach(
      id,
      @knowledge.config()[:telemetry_prefix] ++ [:query],
      fn _event, _measures, %{query: sql}, _ ->
        if sql =~ "knowledge.usage_log", do: send(test, {:log_read, sql})
      end,
      nil
    )

    result = fun.()
    :telemetry.detach(id)
    {result, received([])}
  end

  defp received(acc) do
    receive do
      {:log_read, sql} -> received([sql | acc])
    after
      0 -> acc
    end
  end

  test "OG3 OG4 a new network offers first_answer, then second_person, then nothing", %{
    network: network,
    boss: boss,
    call: call
  } do
    assert %{"next" => "first_answer", "instruction" => instruction} =
             whoami(call, boss.token)["onboarding"]

    assert instruction =~ "action decline"

    publish(call, boss.token)
    assert %{"answered" => true} = ask(call, boss.token)
    assert next(call, boss.token) == "second_person"

    ana = person(network, "ana")
    ask(call, ana.token)
    refute Map.has_key?(whoami(call, boss.token), "onboarding")
    assert %{"next" => "done"} = ok(onboarding(call, boss.token, "guide"))
  end

  test "OG3 two agents of the same person count as one person", %{
    network: network,
    boss: boss,
    call: call
  } do
    publish(call, boss.token)
    ask(call, boss.token)
    ask(call, key(network, boss.user))

    assert next(call, boss.token) == "second_person"
  end

  test "OG3 a search that is not answered and an audit entry reach nothing", %{
    network: network,
    boss: boss,
    call: call
  } do
    id = publish(call, boss.token)

    assert %{"answered" => false} =
             ok(call.(boss.token, "search", %{"question" => "Zeppelins fly above bakeries?"}))

    auditor =
      person(network, "eva", ["role:auditor"], false, [
        "knowledge.claim.read",
        "knowledge.claim.audit"
      ])

    ok(call.(auditor.token, "history", %{"id" => id, "includeQueries" => true}))

    assert [%{kind: :audit}] =
             Tejente.Knowledge.Shared.Infrastructure.EctoUsageLog.list(Scope.new(network), %{})
             |> Enum.filter(& &1[:kind])

    assert next(call, boss.token) == "first_answer"
  end

  test "OG2 after decline no agent of that person is offered it, the others are, and guide works",
       %{network: network, boss: boss, call: call} do
    other_agent = key(network, boss.user)
    ana = person(network, "ana")

    assert ok(onboarding(call, boss.token, "decline")) == %{"declined" => true}
    assert ok(onboarding(call, boss.token, "decline")) == %{"declined" => true}

    refute Map.has_key?(whoami(call, boss.token), "onboarding")
    refute Map.has_key?(whoami(call, other_agent), "onboarding")
    assert next(call, ana.token) == "orientation"

    assert %{"role" => "administrator", "guide" => guide, "next" => "first_answer"} =
             ok(onboarding(call, other_agent, "guide"))

    assert guide == Guides.text(:administrator)
    refute Map.has_key?(whoami(call, other_agent), "onboarding")
  end

  test "OG5 who joins an old network gets orientation until they read the guide or decline", %{
    network: network,
    boss: boss,
    call: call
  } do
    age_network(network, 400)
    refute Map.has_key?(whoami(call, boss.token), "onboarding")

    ana = person(network, "ana")
    luis = person(network, "luis")
    assert next(call, ana.token) == "orientation"
    assert next(call, ana.token) == "orientation"

    assert %{"role" => "member", "guide" => guide} = ok(onboarding(call, ana.token, "guide"))
    assert guide == Guides.text(:member)
    refute Map.has_key?(whoami(call, ana.token), "onboarding")

    ok(onboarding(call, luis.token, "decline"))
    refute Map.has_key?(whoami(call, luis.token), "onboarding")
  end

  test "OG4 OG5 the windows go by the dates of the network and of the membership", %{
    network: network,
    boss: boss,
    call: call
  } do
    ana = person(network, "ana")
    age_network(network, 29)
    age_member(network, "ana", 13)
    assert next(call, boss.token) == "first_answer"
    assert next(call, ana.token) == "orientation"

    age_network(network, 31)
    age_member(network, "ana", 15)
    refute Map.has_key?(whoami(call, boss.token), "onboarding")
    refute Map.has_key?(whoami(call, ana.token), "onboarding")

    forget_joining(network, "ana")
    refute Map.has_key?(whoami(call, ana.token), "onboarding")
  end

  test "OG5 a key that may not read claims is offered nothing and may not ask", %{
    network: network,
    call: call
  } do
    narrow = person(network, "ana", [], false, ["knowledge.area.read"])

    refute Map.has_key?(whoami(call, narrow.token), "onboarding")

    for action <- ~w(guide decline) do
      assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
               onboarding(call, narrow.token, action)
    end

    assert choices(network) == []
  end

  test "OG7 a search answered from a restricted area changes nothing for who cannot read it", %{
    port: port
  } do
    network =
      create_network(unique("restricted"), [
        %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
        %{
          "id" => "money",
          "owner" => "role:partner",
          "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
        }
      ])

    call = fn token, tool, args -> call(port, token, network, tool, args) end
    boss = person(network, "boss", [], true)
    partner = person(network, "marta", ["role:partner"])

    before = {whoami(call, boss.token)["onboarding"], ok(onboarding(call, boss.token, "guide"))}

    args = %{
      "requestId" => unique("req"),
      "type" => "new",
      "area" => "money",
      "text" => @criterion,
      "source" => %{"location" => "drive://money", "excerpt" => @criterion}
    }

    ok(call.(partner.token, "propose", args))
    assert %{"answered" => true} = ask(call, partner.token)

    assert {whoami(call, boss.token)["onboarding"], ok(onboarding(call, boss.token, "guide"))} ==
             before

    assert %{"next" => "second_person"} = ok(onboarding(call, partner.token, "guide"))
  end

  test "OG8 outside the windows and after a no, whoami makes no read of the log of searches", %{
    network: network,
    boss: boss,
    call: call
  } do
    {found, reads} = log_reads(fn -> next(call, boss.token) end)
    assert found == "first_answer"
    # one read, a range of the index by network and date
    assert [read] = reads
    assert read =~ "network_id = $1 AND at >= "

    ana = person(network, "ana")
    assert {"orientation", []} = log_reads(fn -> next(call, ana.token) end)

    ok(onboarding(call, boss.token, "decline"))
    assert {nil, []} = log_reads(fn -> next(call, boss.token) end)

    age_network(network, 31)
    age_member(network, "ana", 15)
    carla = person(network, "carla", ["role:admin"], true)
    assert {nil, []} = log_reads(fn -> next(call, carla.token) end)
    assert {nil, []} = log_reads(fn -> next(call, ana.token) end)
  end

  test "OG8 a failure in this part is logged and whoami answers without it", %{
    boss: boss,
    call: call
  } do
    store = Application.get_env(:tejente_web, TejenteWeb.Composition)

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      Keyword.put(store || [], :onboarding, __MODULE__.BrokenStore)
    )

    on_exit(fn -> Application.put_env(:tejente_web, TejenteWeb.Composition, store || []) end)

    log =
      capture_log(fn ->
        body = whoami(call, boss.token)
        refute Map.has_key?(body, "onboarding")
        assert %{"network" => _, "admin" => true} = body
      end)

    assert log =~ "left out the onboarding"
  end

  test "OG8 a refusal of this part is logged too, and whoami answers without it", %{
    boss: boss,
    call: call
  } do
    before = Application.get_env(:tejente_web, TejenteWeb.Composition)

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      Keyword.put(before || [], :onboarding, __MODULE__.RefusingStore)
    )

    on_exit(fn -> Application.put_env(:tejente_web, TejenteWeb.Composition, before || []) end)

    log = capture_log(fn -> refute Map.has_key?(whoami(call, boss.token), "onboarding") end)

    assert log =~ "left out the onboarding: forbidden"
  end

  defmodule RefusingStore do
    def get(_scope, _actor),
      do: raise(Tejente.Knowledge.Shared.Domain.DomainError.new(:forbidden, "no"))
  end

  defmodule BrokenStore do
    def get(_scope, _actor), do: raise("the store is gone")
  end

  test "OG9 a suspended network gives the guide without recording and refuses the no", %{
    network: network,
    boss: boss,
    call: call
  } do
    :ok = SuspendNetwork.run(%{actor: Actor.system(), id: network}) |> done()
    told(%NetworkSuspended{network_id: network})

    assert %{"guide" => _} = ok(onboarding(call, boss.token, "guide"))

    assert %{error?: true, body: %{"error" => %{"code" => "network_suspended"}}} =
             onboarding(call, boss.token, "decline")

    refute Map.has_key?(whoami(call, boss.token), "onboarding")
    assert choices(network) == []
  end

  test "OG9 deleting a network deletes its rows, and it answers nothing", %{
    network: network,
    boss: boss,
    call: call
  } do
    ok(onboarding(call, boss.token, "decline"))
    assert choices(network) == [["boss"]]

    :ok = DeleteNetwork.run(%{actor: Actor.system(), id: network}) |> done()
    told(%NetworkDeleted{network_id: network})
    assert choices(network) == []

    assert %{error?: true} = onboarding(call, boss.token, "guide")
    assert EctoNetworkData.any?(Scope.new(network)) == false
  end

  defp done(:ok), do: :ok
  defp done({:ok, _}), do: :ok

  # what `knowledge` hears of its networks, without waiting for the consumer of the events
  defp told(event), do: :ok = NetworkStatusSubscriber.handle(event)

  test "OG10 the guides name only tools and actions that the server declares", %{
    port: port,
    network: network,
    boss: boss
  } do
    %{message: %{"result" => %{"tools" => listed}}} =
      rpc(port, boss.token, network, "tools/list", %{})

    tools = TejenteWeb.Mcp.Definitions.tools() |> Enum.map(&to_string/1)
    assert Enum.any?(listed, &(&1["name"] == "onboarding"))

    for role <- Guides.roles(),
        [_, name] <- Regex.scan(~r/`([^`]+)`/, Guides.text(role)) do
      cond do
        name in tools ->
          :ok

        # an argument of `propose` and the first area of a network (ON41)
        name == "dryRun" ->
          assert dry_run?()

        name == "general" ->
          :ok

        true ->
          flunk("the guide of the #{role} names `#{name}`, which the server does not declare")
      end
    end
  end

  defp dry_run?,
    do: Map.has_key?(TejenteWeb.Mcp.Definitions.input(:propose).properties, :dryRun)

  test "OG10 help covers the tool, and its description says when to use it", %{
    boss: boss,
    call: call
  } do
    assert %{"actions" => actions} = ok(call.(boss.token, "help", %{"tool" => "onboarding"}))
    assert Enum.map(actions, & &1["name"]) == ~w(guide decline)

    description = TejenteWeb.Mcp.Definitions.Onboarding.description()
    assert description =~ "where to start"
    assert description =~ "how the network works"
  end

  test "OG1 OG3 following the administrator's guide, a second person asks and whoami falls silent",
       %{network: network, boss: boss, call: call} do
    assert next(call, boss.token) == "first_answer"
    assert %{"guide" => "# First useful answer" <> _} = ok(onboarding(call, boss.token, "guide"))

    # step 3: a dry run on `general`; step 5: propose and approve; step 6: ask it as a colleague would
    dry = %{
      "requestId" => unique("req"),
      "type" => "new",
      "area" => "general",
      "text" => @criterion,
      "dryRun" => true,
      "source" => %{"location" => "what the person said", "excerpt" => @criterion}
    }

    ok(call.(boss.token, "propose", dry))
    id = publish(call, boss.token)

    assert %{"answered" => true, "results" => [%{"id" => ^id, "state" => "active"} | _]} =
             ask(call, boss.token)

    assert next(call, boss.token) == "second_person"

    # the key holds nothing on areas, and it was not needed
    refute "networks.area.manage" in ApiKeyProfiles.for_scopes(~w(read write decide))

    ana = person(network, "ana")
    assert %{"answered" => true, "results" => [%{"id" => ^id} | _]} = ask(call, ana.token)
    refute Map.has_key?(whoami(call, boss.token), "onboarding")
  end
end
