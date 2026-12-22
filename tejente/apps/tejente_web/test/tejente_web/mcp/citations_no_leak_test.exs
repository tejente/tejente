defmodule TejenteWeb.Mcp.CitationsNoLeakTest do
  # EV17 (SPRINT-086), over MCP: two networks made by this test, alike but for how often the document
  # repeats its rule. Whoever sees the claim and not the document gets the same answers from both.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Ingest.Application.RunImports
  alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouter, OpenRouterLlm, TextReader}
  alias TejenteWeb.Composition

  @rule "Roofs always use a membrane of EPDM."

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
      Keyword.merge(composition || [], llm: OpenRouterLlm, reader: TextReader)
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

  # the rule said `times` in a document only `boss` reads; the answers of `outsider`, who reviews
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
    as_boss = &ok(port, boss, network, &1, &2)

    content = String.duplicate(@rule <> "\n\n", 3)

    %{"documentId" => document} =
      as_boss.("custody", %{
        "action" => "deposit",
        "requestId" => unique("req"),
        "area" => "rules",
        "title" => "Secretbook",
        "name" => "secretbook.md",
        "text" => content
      })

    as_boss.("custody", %{
      "action" => "share",
      "requestId" => unique("req"),
      "documentId" => document,
      "shareWith" => ["boss"]
    })

    as_boss.("ingest", %{
      "requestId" => unique("req"),
      "area" => "rules",
      "source" => %{"location" => "drive://handbook"},
      "documentId" => document
    })

    {:ok, config, _} = Composition.load_config(network)
    d = Composition.deps(network, config)
    {:ok, %{finished: [_]}} = RunImports.run(d)
    [claim] = d.claims.list(d.scope, %{states: [:proposed]})

    assert [%{"counts" => counts}] = as_boss.("list_imports", %{})["imports"]
    assert Map.get(counts, "joined", 0) == times - 1

    calls = [
      {"get_claim", %{"id" => claim.id, "includeEvidence" => true}},
      {"explore", %{"mode" => "to_review"}},
      {"history", %{"id" => claim.id, "detail" => true}},
      {"pending", %{}},
      {"list_imports", %{}},
      {"search", %{"question" => @rule}}
    ]

    for {tool, args} <- calls do
      {tool, call(port, outsider, network, tool, args)}
    end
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
    once = port |> world(1) |> Map.new() |> normalize()
    repeated = port |> world(3) |> Map.new() |> normalize()

    assert once["get_claim"]["error?"] == false
    assert once["get_claim"]["body"]["evidence"] == []
    assert repeated == once

    text = JSON.encode!(repeated)
    refute text =~ "joined"
    refute text =~ "secretbook"
    refute text =~ "Secretbook"
  end
end
