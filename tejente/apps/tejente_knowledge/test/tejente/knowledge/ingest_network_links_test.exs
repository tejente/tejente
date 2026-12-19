defmodule Tejente.Knowledge.IngestNetworkLinksTest do
  @moduledoc """
  An ingest with `suggest_links: :network` also offers the model the active claims the importer can
  see, and keeps links to them as the typed `pending_links` of the proposal (IN13, L4). Nothing the
  importer cannot see is ever offered (VI1).
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Ingest.Application.{DropLink, Ingest, RunImports}
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @fee "The partners' fee for the Benimaclet project is 12 000 euros."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @wool_10 "Ventilated facade insulation uses 10 cm mineral wool in zone B."
  @thermal "Facade walls must keep the transmittance under the limit of the climate zone."

  defp claimish(text), do: %{"text" => text, "excerpt" => text}

  # The model extracts `text` and, when asked for links, links it to `to` (a text) if offered.
  defp model(w, text, to) do
    ScriptedLlm.respond(w.env, fn req ->
      if String.starts_with?(req.system, "You find the links"),
        do: links_answer(req.prompt, text, to),
        else: %{"claims" => [claimish(text)]}
    end)
  end

  defp links_answer(prompt, text, to) do
    ids =
      for [id, t] <- Regex.scan(~r/^(\S+): (.*)$/m, prompt, capture: :all_but_first),
          into: %{},
          do: {t, id}

    %{"links" => for(id <- List.wrap(ids[to]), do: link(ids[text], id))}
  end

  defp link(from, to) do
    %{"from" => from, "to" => to, "type" => "uses", "confidence" => 0.9, "reason" => "Norm."}
  end

  defp import!(w, text) do
    {:ok, r} =
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: "building-solutions",
        source: %{
          location: "drive://note.txt",
          file: %{content: text, name: "note.txt", media_type: "text/plain"}
        }
      })

    {:ok, _} = RunImports.run(w.d)
    r.job_id
  end

  defp proposal(w, job_id),
    do: db(w).claims |> OMap.values() |> Enum.find(&(&1.import && &1.import.job == job_id))

  defp link_prompts(w) do
    for req <- ScriptedLlm.calls(w.env),
        String.starts_with?(req.system, "You find the links"),
        do: req.prompt
  end

  defp world_with_norms(config) do
    w = Tejente.Knowledge.Test.Fixture.setup(config: config)
    norm = active_claim(w, area: "regulations", text: @zone_b)
    hidden = active_claim(w, area: "projects", text: @fee, visibility: "role:partner")
    %{w: w, norm: norm, hidden: hidden}
  end

  describe "targets from the network (IN13, VI1)" do
    test "IN13 a claim visible to the importer is offered, and a link to it waits as a pending link" do
      %{w: w, norm: norm} = world_with_norms(suggest_links: :network, weak_threshold: 0.0)
      model(w, @thermal, @zone_b)
      job_id = import!(w, @thermal)

      assert [prompt] = link_prompts(w)
      assert prompt =~ "Targets:"
      assert prompt =~ @zone_b

      p = proposal(w, job_id)

      assert [%{to: ^norm, type: :uses, confidence: 0.9, reason: "Norm."}] = p.pending_links

      assert Map.take(Map.new(OMap.get(db(w).imports, job_id).counts), [:links_suggested]) == %{
               links_suggested: 1
             }
    end

    test "VI1 a claim the importer cannot see is never offered to the model" do
      %{w: w, hidden: hidden} = world_with_norms(suggest_links: :network, weak_threshold: 0.0)
      model(w, @thermal, @zone_b)
      import!(w, @thermal)

      refute Enum.any?(link_prompts(w), &(&1 =~ "12 000"))
      assert claim(w, hidden).state == :active
    end

    test "IN13 a proposal that updates a claim gets no links, and is not offered as a target" do
      w =
        Tejente.Knowledge.Test.Fixture.setup(
          config: [suggest_links: :network, weak_threshold: 0.0]
        )

      wool = active_claim(w, area: "building-solutions", text: @wool)
      active_claim(w, area: "regulations", text: @zone_b)
      model(w, @wool_10, @zone_b)
      job_id = import!(w, @wool_10)

      p = proposal(w, job_id)
      assert p.about == wool
      assert link_prompts(w) == []
      assert p.pending_links in [nil, []]
    end

    test "IN13 a claim that means nothing like the proposal is not offered, and no call is made" do
      w = Tejente.Knowledge.Test.Fixture.setup(config: [suggest_links: :network])
      active_claim(w, area: "regulations", text: @zone_b)
      model(w, @thermal, @zone_b)
      job_id = import!(w, @thermal)

      assert link_prompts(w) == []
      assert proposal(w, job_id).pending_links in [nil, []]
    end

    test "IN17 with suggest_links on :document no claim of the network is offered, and a lone claim asks nothing" do
      %{w: w} = world_with_norms(suggest_links: :document)
      model(w, @thermal, @zone_b)
      job_id = import!(w, @thermal)

      assert link_prompts(w) == []
      assert proposal(w, job_id).pending_links in [nil, []]
    end

    test "IN15 approving creates the edge to the claim of the network" do
      %{w: w, norm: norm} = world_with_norms(suggest_links: :network, weak_threshold: 0.0)
      model(w, @thermal, @zone_b)
      id = proposal(w, import!(w, @thermal)).id

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, "ana", %{request_id: req(), ids: [id], action: :approve})

      assert %{from: id, to: norm, type: :uses} in db(w).edges
    end
  end

  describe "reviewing links to the network (IN16)" do
    defp review(w, id) do
      {:ok, %{review: %{proposals: ps}}} = Explore.run(w.d, "ana", %{mode: :to_review})
      Enum.find(ps, &(&1.id == id))
    end

    test "IN16 the review queue shows a link to a claim of the network" do
      %{w: w, norm: norm} = world_with_norms(suggest_links: :network, weak_threshold: 0.0)
      model(w, @thermal, @zone_b)
      id = proposal(w, import!(w, @thermal)).id

      assert [%{to: ^norm, text: @zone_b, type: :uses, reason: "Norm.", inherits_doubt: false}] =
               review(w, id).links
    end

    test "IN16 dropping it leaves the proposal without the link and its approval without the edge" do
      %{w: w, norm: norm} = world_with_norms(suggest_links: :network, weak_threshold: 0.0)
      model(w, @thermal, @zone_b)
      job_id = import!(w, @thermal)
      id = proposal(w, job_id).id

      assert {:ok, %{dropped: 1}} =
               DropLink.run(w.d, "ana", %{request_id: req(), id: id, to: norm})

      assert review(w, id).links == []
      assert OMap.get(db(w).imports, job_id).counts.links_removed == 1

      {:ok, _} = Decide.run(w.d, "ana", %{request_id: req(), ids: [id], action: :approve})
      assert db(w).edges == []
    end
  end
end
