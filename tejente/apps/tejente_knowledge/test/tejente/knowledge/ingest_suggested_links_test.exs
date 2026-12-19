defmodule Tejente.Knowledge.IngestSuggestedLinksTest do
  @moduledoc """
  An ingest suggests links between the claims of a segment (IN13, phase 1: `:document`). The links
  wait in the import job and become edges when the second end is approved (IN15); a model that
  fails or answers badly never fails the import (IN14).
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Test.FixtureDocument
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @anchors "The wool is fixed with stainless steel anchors."
  @paint "The facade is finished with a mineral paint."
  @text "# Facades\n#{@wool} #{@anchors} #{@paint}"

  defp claimish(text), do: %{"text" => text, "excerpt" => text}

  defp world(config \\ []), do: Tejente.Knowledge.Test.Fixture.setup(config: config)

  # The model extracts the three claims and answers the links with `links`: a list of
  # `{from_text, to_text, type, confidence}`, or a function of the prompt, or `:fail`.
  defp model(w, links) do
    ScriptedLlm.respond(w.env, fn req ->
      if String.starts_with?(req.system, "You find the links") do
        answer(req.prompt, links)
      else
        %{"claims" => Enum.map([@wool, @anchors, @paint], &claimish/1)}
      end
    end)
  end

  defp answer(_prompt, :fail), do: raise("the model is down")
  defp answer(_prompt, :garbage), do: %{"links" => "none"}

  defp answer(prompt, links) do
    ids =
      prompt
      |> String.split("\n")
      |> Enum.flat_map(fn line ->
        case String.split(line, ": ", parts: 2) do
          [id, text] -> [{text, id}]
          _ -> []
        end
      end)
      |> Map.new()

    %{
      "links" =>
        for {from, to, type, confidence} <- links do
          %{
            "from" => ids[from],
            "to" => ids[to],
            "type" => type,
            "confidence" => confidence,
            "reason" => "The text says so."
          }
        end
    }
  end

  defp import!(w, links) do
    model(w, links)

    {:ok, r} =
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: "building-solutions",
        source: %{
          location: "drive://facades.txt",
          file: %{content: @text, name: "facades.txt", media_type: "text/plain"}
        }
      })

    {:ok, _} = RunImports.run(w.d)
    r.job_id
  end

  defp job(w, id), do: OMap.get(db(w).imports, id)

  defp proposed(w, job_id, text) do
    db(w).claims
    |> OMap.values()
    |> Enum.find(&(&1.import && &1.import.job == job_id && &1.text == text))
  end

  defp decide(w, action, ids) do
    cmd = %{request_id: req(), ids: ids, action: action, reason: "not for us"}
    {:ok, %{results: results} = r} = Decide.run(w.d, "ana", cmd)
    assert Enum.all?(results, & &1.ok), inspect(results)
    r
  end

  describe "suggested links in an ingest (IN13)" do
    test "IN15 the link is created when the second end is approved, in any order" do
      for order <- [[0, 1], [1, 0]] do
        w = world()
        job_id = import!(w, [{@anchors, @wool, "uses", 0.9}])
        ids = Enum.map([@wool, @anchors], &proposed(w, job_id, &1).id)
        [wool, anchors] = ids
        [first, second] = Enum.map(order, &Enum.at(ids, &1))

        decide(w, :approve, [first])
        refute Enum.any?(db(w).edges, &(&1.from == anchors))

        decide(w, :approve, [second])
        assert %{from: anchors, to: wool, type: :uses} in db(w).edges
      end
    end

    test "IN15 a link disappears when either end is rejected" do
      w = world()
      job_id = import!(w, [{@anchors, @wool, "uses", 0.9}])
      [wool, anchors] = Enum.map([@wool, @anchors], &proposed(w, job_id, &1).id)

      decide(w, :reject, [anchors])
      decide(w, :approve, [wool])

      assert db(w).edges == []
    end

    test "IN13 a link below link_threshold is dropped and counted" do
      w = world()
      job_id = import!(w, [{@anchors, @wool, "uses", 0.5}, {@paint, @wool, "uses", 0.8}])

      assert %{links_suggested: 1, links_dropped: 1} =
               Map.take(job(w, job_id).counts, [:links_suggested, :links_dropped])

      assert [%{type: :uses}] = job(w, job_id).links
    end

    test "IN13 at most max_links_per_claim links leave a claim, the most confident first" do
      w = world(max_links_per_claim: 1)

      job_id =
        import!(w, [{@paint, @wool, "uses", 0.75}, {@paint, @anchors, "applies", 0.95}])

      assert [%{type: :applies}] = job(w, job_id).links
      assert job(w, job_id).counts.links_dropped == 1
    end

    test "IN14 a model that fails or answers badly leaves the claims without links" do
      for links <- [:fail, :garbage] do
        w = world()
        job_id = import!(w, links)

        assert job(w, job_id).status == :done
        assert job(w, job_id).counts.proposed == 3
        assert job(w, job_id).links in [nil, []]
        # Either way the job says that the links of its one segment were lost.
        assert job(w, job_id).counts.links_failed == 1
        assert job(w, job_id).counts.links_error =~ ~r/model|usable|down/
      end
    end

    test "IN17 with suggest_links off the links are not even asked for" do
      w = world(suggest_links: :off)
      job_id = import!(w, [{@anchors, @wool, "uses", 0.9}])

      assert job(w, job_id).links in [nil, []]

      refute Enum.any?(
               ScriptedLlm.calls(w.env),
               &String.starts_with?(&1.system, "You find the links")
             )
    end

    test "IN13 a segment with a single claim asks for no links" do
      w = world()
      model(w, [])

      ScriptedLlm.respond(w.env, fn req ->
        if String.starts_with?(req.system, "You find the links"),
          do: raise("asked for links of one claim"),
          else: %{"claims" => [claimish(@wool)]}
      end)

      {:ok, r} =
        Ingest.run(w.d, "ana", %{
          request_id: req(),
          area: "building-solutions",
          source: %{
            location: "drive://one.txt",
            file: %{content: @wool, name: "one.txt", media_type: "text/plain"}
          }
        })

      {:ok, _} = RunImports.run(w.d)
      assert job(w, r.job_id).status == :done
    end
  end

  describe "reviewing the suggested links (IN16)" do
    defp review(w) do
      {:ok, %{review: %{proposals: ps}}} = Explore.run(w.d, "ana", %{mode: :to_review})
      Map.new(ps, &{&1.id, &1})
    end

    test "IN16 the review queue gives each proposal the links that leave it, with their reason" do
      w = world()
      job_id = import!(w, [{@anchors, @wool, "uses", 0.9}])
      [wool, anchors] = Enum.map([@wool, @anchors], &proposed(w, job_id, &1).id)
      queue = review(w)

      assert [%{to: ^wool, text: @wool, type: :uses, reason: "The text says so."} = link] =
               queue[anchors].links

      refute link.inherits_doubt
      assert queue[wool].links == []
    end

    test "IN16 a link to a claim that is not clean says it would inherit the doubt" do
      w = world()
      job_id = import!(w, [{@anchors, @wool, "depends_on", 0.9}])
      [wool, anchors] = Enum.map([@wool, @anchors], &proposed(w, job_id, &1).id)

      # Only a claim that is already in the network can be in doubt: approve it, then doubt it.
      decide(w, :approve, [wool])
      doubtful = Claim.add_suspicion(claim(w, wool), SuspicionCause.new(wool, :source_changed))
      :ok = w.d.claims.save(tx(w.d), doubtful)

      assert [%{to: ^wool, inherits_doubt: true}] = review(w)[anchors].links
    end

    test "IN16 a link to a rejected claim is not shown" do
      w = world()
      job_id = import!(w, [{@anchors, @wool, "uses", 0.9}])
      [wool, anchors] = Enum.map([@wool, @anchors], &proposed(w, job_id, &1).id)
      decide(w, :reject, [wool])

      assert review(w)[anchors].links == []
    end
  end

  # Wall-clock comparisons: `mix test --include timing` (a loaded machine can fail them).
  describe "the cost of suggesting links (IN18)" do
    @describetag :timing
    @latency 80

    # Every model call takes `@latency` ms, as a real one would. The model extracts the sections
    # of the fixture document, gives each statement a phrasing and links each one to the previous.
    defp slow_model(w) do
      ScriptedLlm.respond(w.env, fn req ->
        Process.sleep(@latency)

        cond do
          String.starts_with?(req.system, "You find the links") ->
            slow_links(req.prompt)

          String.starts_with?(req.system, "You write the questions") ->
            slow_questions(req.prompt)

          true ->
            [_, title] = Regex.run(~r/^# (.*)$/m, req.prompt)
            {_, statements} = List.keyfind(FixtureDocument.sections(), title, 0)
            %{"claims" => for(t <- statements, do: claimish(t))}
        end
      end)
    end

    defp lines(prompt) do
      for line <- String.split(prompt, "\n"),
          [id, text] <- [String.split(line, ": ", parts: 2)],
          do: {id, text}
    end

    defp slow_questions(prompt),
      do: %{
        "questions" =>
          for({id, text} <- lines(prompt), do: %{"id" => id, "question" => "What about #{text}"})
      }

    defp slow_links(prompt) do
      ids = Enum.map(lines(prompt), &elem(&1, 0))

      %{
        "links" =>
          for [from, to] <- Enum.chunk_every(ids, 2, 1, :discard) do
            %{
              "from" => to,
              "to" => from,
              "type" => "uses",
              "confidence" => 0.9,
              "reason" => "Follows."
            }
          end
      }
    end

    # Milliseconds the import takes; the fastest of three runs, so a busy machine does not decide.
    defp import_time(suggest) do
      for(_ <- 1..3, do: timed_import(suggest)) |> Enum.min()
    end

    # Claims already in the network, so that `:network` has targets to offer.
    @seed [
      "CTE DB-HE: maximum transmittance in zone B is 0.41.",
      "Site safety meetings are held every Monday at 8:00.",
      "Concrete delivered to the site is tested on arrival."
    ]

    defp timed_import(suggest) do
      w = world(suggest_links: suggest, weak_threshold: 0.0)
      for text <- @seed, do: active_claim(w, area: "projects", text: text)
      slow_model(w)

      {:ok, _} =
        Ingest.run(w.d, "ana", %{
          request_id: req(),
          area: "building-solutions",
          source: %{
            location: "drive://fixture.txt",
            file: %{
              content: FixtureDocument.text(),
              name: "fixture.txt",
              media_type: "text/plain"
            }
          }
        })

      {micros, {:ok, _}} = :timer.tc(fn -> RunImports.run(w.d) end)

      # The comparison means nothing if the links were not really asked for, or were asked for
      # when they should not be: 3 statements per segment, 2 links each, 4 segments.
      [job] = OMap.values(db(w).imports)
      assert length(job.links || []) == if(suggest == :off, do: 0, else: 8)

      offered = Enum.count(link_prompts(w), &(&1 =~ "Targets:"))
      assert offered > 0 == (suggest == :network)
      micros / 1000
    end

    defp link_prompts(w) do
      for req <- ScriptedLlm.calls(w.env),
          String.starts_with?(req.system, "You find the links"),
          do: req.prompt
    end

    test "IN18 suggesting links adds at most 15 % to the import of the fixture document" do
      off = import_time(:off)
      on = import_time(:document)

      assert on <= off * 1.15,
             "off: #{Float.round(off, 1)} ms, document: #{Float.round(on, 1)} ms " <>
               "(+#{Float.round((on / off - 1) * 100, 1)} %)"
    end

    test "IN18 offering the claims of the network adds at most 15 % too" do
      off = import_time(:off)
      on = import_time(:network)

      assert on <= off * 1.15,
             "off: #{Float.round(off, 1)} ms, network: #{Float.round(on, 1)} ms " <>
               "(+#{Float.round((on / off - 1) * 100, 1)} %)"
    end
  end
end
