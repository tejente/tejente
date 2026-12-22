defmodule Tejente.Knowledge.TraceHistoryTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.History.Application.{History, Trace}
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Test.InMemory.{Clock, UsageLog}

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @bridge "Thermal bridge detail for ventilated facades in zone B."

  defp scenario do
    w = setup()
    norm = active_claim(w, area: "regulations", text: @zone_b)
    wool = active_claim(w, area: "building-solutions", text: @wool)
    bridge = active_claim(w, area: "building-solutions", text: @bridge)
    link(w, wool, norm)
    link(w, bridge, norm)
    :ok = w.d.graph.add(tx(w.d), %{from: "project:benimaclet", to: wool, type: :uses})
    %{w: w, norm: norm, wool: wool, bridge: bridge}
  end

  defp trace(w, actor, cmd) do
    {:ok, r} = Trace.run(w.d, actor, cmd)
    r
  end

  defp history(w, actor, cmd) do
    {:ok, r} = History.run(w.d, actor, cmd)
    r
  end

  defp hide(w, id),
    do: :ok = w.d.claims.save(tx(w.d), %{claim(w, id) | visibility: "role:site-manager"})

  describe "trace (ADR-011)" do
    test "TH1 downwards: what depends on a claim, with states and a summary" do
      %{w: w, norm: norm, wool: wool, bridge: bridge} = scenario()
      r = trace(w, "pedro", %{id: norm})

      assert %{id: ^norm, state: :active} = r.root

      assert Enum.map(r.nodes, &{&1.id, &1.parent, &1.depth, &1.link}) == [
               {wool, norm, 1, :depends_on},
               {bridge, norm, 1, :depends_on},
               {"project:benimaclet", wool, 2, :uses}
             ]

      assert r.summary == %{claims: 2, external: 1, by_state: %{active: 2}}
    end

    test "TH1 upwards: what a claim depends on" do
      %{w: w, norm: norm, wool: wool} = scenario()
      r = trace(w, "pedro", %{id: wool, direction: :up})
      assert Enum.map(r.nodes, &{&1.id, &1.direction}) == [{norm, :up}]
    end

    test "TH1 respects depth and link types" do
      %{w: w, norm: norm} = scenario()
      assert length(trace(w, "pedro", %{id: norm, depth: 1}).nodes) == 2
      assert trace(w, "pedro", %{id: norm, types: [:uses]}).nodes == []

      assert {:error, %{code: :invalid_input}} =
               Trace.run(w.d, "pedro", %{id: norm, depth: 11})
    end

    test "TH2 counts hidden nodes and keeps their visible descendants" do
      %{w: w, norm: norm, wool: wool} = scenario()
      hide(w, wool)

      r = trace(w, "pedro", %{id: norm})
      assert r.hidden == 1
      refute Enum.find(r.nodes, &(&1.id == wool))
      assert %{hidden: true, parent: ^norm} = Enum.find(r.nodes, &(&1.id == "hidden-1"))
      assert %{parent: "hidden-1"} = Enum.find(r.nodes, &(&1.id == "project:benimaclet"))
    end

    test "TH3 an external node can be the start; an unknown node is not found" do
      %{w: w, wool: wool} = scenario()
      assert hd(trace(w, "pedro", %{id: "project:benimaclet", direction: :up}).nodes).id == wool

      assert {:error, %{code: :not_found}} =
               Trace.run(w.d, "pedro", %{id: "project:nowhere"})
    end
  end

  describe "history (ADR-011)" do
    test "TH4 lists a claim's events, including its disputes, as readable lines" do
      %{w: w, wool: wool} = scenario()
      Clock.advance_days(w.env, 10)

      {:ok, %{dispute_id: dispute_id}} =
        Dispute.run(w.d, "pedro", %{
          request_id: req(),
          id: wool,
          type: :doubtful,
          reason: "6 cm on site."
        })

      {:ok, _} =
        Decide.run(w.d, "ana", %{request_id: req(), ids: [dispute_id], action: :approve})

      r = history(w, "pedro", %{id: wool})
      lines = Enum.map(r.entries, & &1.summary)
      assert hd(lines) == "proposed"
      assert "published (active)" in lines
      assert "dispute opened (doubtful)" in lines

      assert r.entries
             |> Enum.chunk_every(2, 1, :discard)
             |> Enum.all?(fn [a, b] -> DateTime.compare(a.at, b.at) != :gt end)
    end

    test "TH4 reconstructs a claim as it was on a date" do
      %{w: w, norm: norm} = scenario()
      before = Context.now(w.d)
      Clock.advance_days(w.env, 30)

      active_claim(w,
        area: "regulations",
        type: :change,
        about: norm,
        text: "Zone B transmittance is 0.35."
      )

      assert history(w, "pedro", %{id: norm, at: before}).claim.text == @zone_b
      refute Map.has_key?(history(w, "pedro", %{id: norm}), :claim)
      assert claim(w, norm).text =~ "0.35"
      assert %{claim: nil} = history(w, "pedro", %{id: norm, at: ~U[2020-01-01 00:00:00Z]})
    end

    test "TH4 reconstructs an area on a date, hiding what the actor cannot see" do
      %{w: w, wool: wool, bridge: bridge} = scenario()
      then = Context.now(w.d)
      Clock.advance_days(w.env, 1)
      active_claim(w, area: "building-solutions", text: "Roof waterproofing uses EPDM.")
      hide(w, bridge)

      r = history(w, "pedro", %{area: "building-solutions", at: then})
      assert Enum.map(r.claims, & &1.id) == [wool]
      refute Enum.any?(r.entries, &(&1.stream == "claim:#{bridge}"))
    end

    test "TH5 opens the stored source, or says there is no copy" do
      w = setup()

      {:ok, r} =
        Propose.run(
          w.d,
          "marta",
          cmd(
            area: "projects",
            text: "Benimaclet facade uses 10 cm wool.",
            source: %{
              location: "drive://x.pdf",
              file: %{content: <<1, 2>>, name: "x.pdf", media_type: "application/pdf"}
            }
          )
        )

      copied = history(w, "marta", %{id: r.claim_id, open_source: true})

      # EV14: a file that is not text gives no content
      assert %{copy: true, media_type: "application/pdf"} = copied.source
      refute Map.has_key?(copied.source, :content)

      {:ok, t} =
        Propose.run(
          w.d,
          "marta",
          cmd(
            area: "projects",
            text: "Sueca facade uses 6 cm cork.",
            source: %{
              location: "drive://x.md",
              file: %{content: "# Sueca", name: "x.md", media_type: "text/markdown"}
            }
          )
        )

      assert %{copy: true, content: "# Sueca", media_type: "text/markdown"} =
               history(w, "marta", %{id: t.claim_id, open_source: true}).source

      ref = active_claim(w, area: "projects", text: "Sueca street project was delivered in 2025.")
      assert %{copy: false} = history(w, "marta", %{id: ref, open_source: true}).source
    end

    test "TH6 the query log needs audit permission, and reading it is recorded" do
      %{w: w, wool: wool} = scenario()
      {:ok, _} = Search.run(w.d, "pedro", %{question: "facade insulation zone B"})

      assert {:error, %{code: :forbidden}} =
               History.run(w.d, "pedro", %{id: wool, include_queries: true})

      r = history(w, "eva", %{id: wool, include_queries: true})
      assert Enum.map(r.queries, & &1.actor) == ["pedro"]
      assert %{actor: "eva", kind: :audit} = List.last(UsageLog.entries(w.d.scope))
    end

    test "TH6 needs exactly one of id or area" do
      w = setup()
      assert {:error, %{code: :invalid_input}} = History.run(w.d, "pedro", %{})

      assert {:error, %{code: :invalid_input}} =
               History.run(w.d, "pedro", %{id: "claim_1", area: "projects"})
    end
  end
end
