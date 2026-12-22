defmodule TejenteWeb.Mcp.CitationsNoLeakTest do
  # EV17 (SPRINT-086), over MCP: two networks made by this test, alike but for how often the document
  # repeats its rule. `outsider` sent the import and reviews it, and then stopped being able to read the
  # document: it gets the same answers from both networks, and so does the owner in the import's notice.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Ingest.Application.RunImports
  alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouter, OpenRouterLlm}
  alias TejenteWeb.Composition

  @rule "Roofs always use a membrane of EPDM."

  # one fragment per page, so that each repetition is cited apart
  defmodule Paged do
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

    def types, do: [{"text/markdown", ".md"}]
    def check(_content, _media_type), do: :ok

    def read(content, _media_type) do
      pages = content |> String.split("\f") |> Enum.with_index(1)
      {:ok, for({text, page} <- pages, do: %{page: page, text: text})}
    end
  end

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup do
    composition = Application.get_env(:tejente_web, Composition)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.merge(composition || [], llm: OpenRouterLlm, reader: Paged)
    )

    on_exit(fn ->
      Application.put_env(:tejente_web, Composition, composition || [])
      Application.delete_env(:tejente_knowledge, OpenRouter)
    end)
  end

  # the model finds the rule as often as `times`
  defp model(times) do
    claims = for _ <- 1..times, do: %{text: @rule, excerpt: @rule}
    answer = %{message: %{content: JSON.encode!(%{claims: claims})}, finish_reason: "stop"}

    Application.put_env(:tejente_knowledge, OpenRouter,
      llm_model: "a/chat",
      api_key: "k",
      post: fn _url, _headers, _body -> {:ok, 200, JSON.encode!(%{choices: [answer]})} end
    )
  end

  defp ok(port, token, network, tool, args) do
    assert %{error?: false, body: body} = call(port, token, network, tool, args)
    body
  end

  # the rule said `times` in a document `boss` keeps; what `outsider` and the owner are told
  defp world(port, times) do
    model(times)

    network =
      create_network(unique("cite"), [
        %{
          "id" => "rules",
          "owner" => "role:boss",
          "policy" => %{
            "level" => "reviewed",
            "delegations" => [%{"to" => "outsider", "actions" => ["approve", "reject"]}]
          }
        }
      ])

    boss = member(network, "boss", :person, ["role:boss"])
    outsider = member(network, "outsider", :person, [])
    as = fn token -> &ok(port, token, network, &1, &2) end

    share =
      &as.(boss).("custody", Map.merge(&1, %{"action" => "share", "requestId" => unique("req")}))

    %{"documentId" => document} =
      as.(boss).("custody", %{
        "action" => "deposit",
        "requestId" => unique("req"),
        "area" => "rules",
        "title" => "Secretbook",
        "name" => "secretbook.md",
        "text" => Enum.join([@rule, @rule, @rule], "\f")
      })

    share.(%{"documentId" => document, "shareWith" => ["boss", "outsider"]})

    as.(outsider).("ingest", %{
      "requestId" => unique("req"),
      "area" => "rules",
      "source" => %{"location" => "drive://handbook"},
      "documentId" => document
    })

    {:ok, config, _} = Composition.load_config(network)
    d = Composition.deps(network, config)
    {:ok, %{finished: [_]}} = RunImports.run(d)
    [claim] = d.claims.list(d.scope, %{states: [:proposed]})

    # while it can read the document it is told, and sees a citation for each time
    assert [%{"counts" => counts}] = as.(outsider).("list_imports", %{})["imports"]
    assert Map.get(counts, "joined", 0) == times - 1
    before = as.(outsider).("get_claim", %{"id" => claim.id, "includeEvidence" => true})
    assert length(before["evidence"]) == times

    share.(%{"documentId" => document, "unshare" => ["outsider"]})

    calls = [
      {"get_claim", %{"id" => claim.id, "includeEvidence" => true}},
      {"explore", %{"mode" => "to_review"}},
      {"history", %{"id" => claim.id, "detail" => true}},
      {"pending", %{}},
      {"list_imports", %{}},
      {"search", %{"question" => @rule}}
    ]

    answers =
      Map.new(calls, fn {tool, args} -> {tool, call(port, outsider, network, tool, args)} end)

    owner = for n <- d.outbox.pending(d.scope, 1000), n.recipient == "role:boss", do: n.summary
    assert Enum.any?(owner, &(&1 =~ "Import of"))

    Map.put(answers, "owner notices", Enum.sort(owner))
  end

  # what differs between two networks by being two
  defp normalize(answers) do
    answers
    |> JSON.encode!()
    |> String.replace(
      ~r/(claim|document|import|event|job|notice|req)_[0-9a-f-]+|cite-[0-9a-f]+/,
      "x"
    )
    |> String.replace(~r/\d{4}-\d\d-\d\dT[\d:.]+Z/, "t")
    |> JSON.decode!()
  end

  test "EV17 the joined count and the citations say nothing to who cannot read the document", %{
    port: port
  } do
    once = port |> world(1) |> normalize()
    repeated = port |> world(3) |> normalize()

    assert once["get_claim"]["error?"] == false
    assert once["get_claim"]["body"]["evidence"] == []
    assert [_] = once["list_imports"]["body"]["imports"]
    assert repeated == once

    text = JSON.encode!(repeated)
    refute text =~ "joined"
    refute text =~ "secretbook"
    refute text =~ "Secretbook"
  end
end
