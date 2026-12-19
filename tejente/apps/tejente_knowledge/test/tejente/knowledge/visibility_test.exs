defmodule Tejente.Knowledge.VisibilityTest do
  # Guards for ADR-025: writes never reveal, to someone who cannot see them, claims or areas.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [db: 1, tx: 1]

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.History.Application.History
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  @secret "Benimaclet bid ceiling is 1.2 million euros."
  @fee "Partner fee is 18 percent."

  defp areas do
    [
      %Area{id: "projects", owner: "role:partner", policy: Fixture.policy(level: :open)},
      %Area{
        id: "bids",
        owner: "role:partner",
        policy: Fixture.policy(level: :open, default_visibility: "role:partner")
      }
    ]
  end

  defp actors do
    [
      %{id: "marta", kind: :person, roles: ["role:partner"]},
      %{id: "pedro", kind: :person, roles: []}
    ]
  end

  defp proposal(area, text, extra \\ %{}) do
    Map.merge(
      %{
        request_id: Fixture.req(),
        type: :new,
        area: area,
        text: text,
        source: %{location: "drive://x"}
      },
      extra
    )
  end

  defp propose(w, actor, cmd) do
    {:ok, r} = Propose.run(w.d, actor, cmd)
    r
  end

  defp report(w, actor, question) do
    {:ok, r} = ReportGap.run(w.d, actor, %{request_id: Fixture.req(), question: question})
    r
  end

  defp world do
    w = Fixture.setup(areas: areas(), actors: actors())
    secret = propose(w, "marta", proposal("bids", @secret)).claim_id

    hidden =
      propose(w, "marta", proposal("projects", @fee, %{visibility: "role:partner"})).claim_id

    %{w: w, secret: secret, hidden: hidden}
  end

  describe "writes and visibility" do
    test "VI1 an area the actor cannot see does not exist for propose and ingest" do
      %{w: w} = world()
      missing = &match?(%{status: :rejected, violations: [%{code: :area_not_found}]}, &1)

      assert missing.(propose(w, "pedro", proposal("bids", @secret, %{dry_run: true})))
      assert missing.(propose(w, "pedro", proposal("bids", "Anything.")))

      {:ok, r} =
        Ingest.run(w.d, "pedro", %{
          request_id: "i",
          area: "bids",
          source: %{location: "drive://x"}
        })

      assert missing.(r)
    end

    test "VI1 does not report a hidden claim as a possible duplicate" do
      %{w: w, hidden: hidden} = world()
      probe = &propose(w, &1, proposal("projects", @fee, %{dry_run: true}))

      assert probe.("pedro")[:possible_duplicate] == nil
      assert probe.("marta").possible_duplicate.id == hidden
    end

    test "GA4 report_gap does not reveal the area or owner of what the actor cannot see" do
      %{w: w} = world()

      assert {:error, %{code: :area_not_found}} =
               ReportGap.run(w.d, "pedro", %{
                 request_id: "g",
                 question: "x",
                 suggested_area: "bids"
               })

      assert report(w, "pedro", @secret)[:area] == nil

      partners = report(w, "marta", "Which bid ceiling for Benimaclet?")
      assert partners.area == "bids"

      # SPRINT-034 (ADR-071): the gap of an area that is not there for pedro is not joined, or `count` would
      # say that somebody asked about it: his question gets its own, as if that gap did not exist
      own = report(w, "pedro", "Which bid ceiling for Benimaclet?")
      assert %{count: 1, is_new: true} = own
      assert own.gap_id != partners.gap_id
      assert own[:area] == nil
      assert own[:assigned_to] == nil
    end
  end

  describe "history and visibility" do
    test "NL7 history names no claim of an area the reader does not read" do
      %{w: w, secret: secret} = world()
      shown = propose(w, "pedro", proposal("projects", "Offers follow the bid ceiling.")).claim_id
      late = propose(w, "pedro", proposal("projects", "Retainage is five percent.")).claim_id
      link = &Link.run(w.d, "marta", %{request_id: Fixture.req(), from: &1, to: &2, type: :uses})

      dispute =
        &Dispute.run(w.d, "marta", %{
          request_id: Fixture.req(),
          id: &1,
          type: &2,
          against: &3,
          reason: "Looks old."
        })

      {:ok, _} = link.(shown, secret)
      # cascade (`cause`), then resolved (`removed`)
      {:ok, %{dispute_id: first}} = dispute.(secret, :doubtful, nil)

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, "marta", %{request_id: Fixture.req(), ids: [first], action: :approve})

      # inherited on linking a disputed one (`causes`, `via`), and a dispute against the hidden one
      {:ok, _} = dispute.(shown, :contradiction, secret)
      {:ok, _} = link.(late, secret)

      for id <- [shown, late] do
        {:ok, %{entries: entries}} =
          History.run(w.d, "pedro", %{id: id}, %{detail: true})

        refute inspect(entries, limit: :infinity) =~ ~s("#{secret}")
        refute Enum.any?(entries, &(&1.summary =~ secret or &1.summary =~ ~r/via\s*$/))
      end

      {:ok, %{entries: entries}} = History.run(w.d, "pedro", %{id: shown})
      assert "suspect: something it depends on changed" in Enum.map(entries, & &1.summary)
    end
  end

  describe "ingest and visibility" do
    defp import_as(actor, area, location) do
      %{w: w, hidden: hidden} = world()
      # A hidden claim imported earlier from the same location, with another content.
      c = OMap.get(db(w).claims, hidden)

      :ok =
        w.d.claims.save(tx(w.d), %{
          c
          | source: Map.merge(c.source, %{location: location, document_fingerprint: "sha256:old"})
        })

      ScriptedLlm.respond(w.env, fn _ -> %{"claims" => [%{"text" => @fee, "excerpt" => @fee}]} end)

      {:ok, _} =
        Ingest.run(w.d, actor, %{
          request_id: "i",
          area: area,
          source: %{
            location: location,
            file: %{content: @fee, name: "a.txt", media_type: "text/plain"}
          }
        })

      {:ok, _} = RunImports.run(w.d)
      %{w: w, hidden: hidden}
    end

    test "IN6 an import casts no doubt on, and does not count as duplicate of, what the importer cannot see" do
      %{w: w, hidden: hidden} = import_as("pedro", "projects", "drive://fees.txt")

      assert OMap.get(db(w).claims, hidden).state == :active

      assert %{proposed: 1, duplicates: 0} =
               db(w).imports |> OMap.values() |> hd() |> Map.fetch!(:counts)
    end

    # SPRINT-034 (ADR-071): the gap the import meets is one the importer may meet. A hidden one would be
    # written into the proposal, which is then refused naming it
    test "IN6 an import does not meet the gap of an area the importer cannot see" do
      %{w: w} = world()
      question = "Which bid ceiling for Benimaclet?"

      {:ok, %{gap_id: gap_id}} =
        ReportGap.run(w.d, "marta", %{request_id: "g", question: question, suggested_area: "bids"})

      ScriptedLlm.respond(w.env, fn _ ->
        %{"claims" => [%{"text" => @fee, "excerpt" => @fee, "questions" => [question]}]}
      end)

      {:ok, _} =
        Ingest.run(w.d, "pedro", %{
          request_id: "i",
          area: "projects",
          source: %{
            location: "drive://fees.txt",
            file: %{content: @fee, name: "a.txt", media_type: "text/plain"}
          }
        })

      {:ok, _} = RunImports.run(w.d)

      job = db(w).imports |> OMap.values() |> hd()
      assert %{proposed: 1, dropped: 0} = job.counts
      refute inspect(job) =~ gap_id
    end

    test "IN6 someone who sees it does" do
      %{w: w, hidden: hidden} = import_as("marta", "projects", "drive://fees.txt")

      # Suspect before reconciling, so the extracted claim is proposed again rather than skipped.
      assert OMap.get(db(w).claims, hidden).state == :suspect
    end
  end
end
