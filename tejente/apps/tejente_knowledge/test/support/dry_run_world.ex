defmodule Tejente.Knowledge.Test.DryRunWorld do
  @moduledoc """
  A world with something to decide for each action on claims, disputes and gaps (SPRINT-140), so a
  simulation and the decision can be compared on the same state. `build/1` takes a world of
  `Fixture.setup/1`; `ids` names what was made and `decisions/1` lists what to decide, and who does.
  """
  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{MoveClaim, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Disputes.Domain.Dispute, as: DisputeRecord
  alias Tejente.Knowledge.Gaps.Domain.Gap

  @doc "A gap, stored as a use case would leave it."
  def gap(w, id, fields) do
    {:ok, [vector]} = w.d.embedder.embed(w.d.scope, ["Question of #{id}?"], :query)

    gap =
      struct!(
        Gap,
        Keyword.merge(
          [
            id: id,
            question: "Question of #{id}?",
            area: "building-solutions",
            vector: vector,
            vector_model: w.d.embedder.model(w.d.scope),
            kind: :real,
            state: :open,
            requesters: ["pedro"],
            count: 1
          ],
          fields
        )
      )

    :ok = w.d.gaps.save(tx(w.d), gap)
    id
  end

  @doc "A duplicate dispute, stored without the use case."
  def duplicate(w, id, claim, against) do
    :ok =
      w.d.disputes.save(tx(w.d), %DisputeRecord{
        id: id,
        claim: claim,
        against: against,
        type: :duplicate,
        reasons: ["Says the same."],
        escalates_at: ~U[2026-12-24 10:00:00Z],
        reporters: ["pedro"]
      })

    id
  end

  def propose(w, actor, fields) do
    {:ok, %{claim_id: id}} = Propose.run(w.d, actor, cmd(fields))
    id
  end

  def dispute(w, actor, fields) do
    {:ok, %{dispute_id: id}} =
      Dispute.run(
        w.d,
        actor,
        Map.merge(%{request_id: req(), reason: "Unsure."}, Map.new(fields))
      )

    id
  end

  @doc "A published claim of `area`."
  def claim_in(w, area, text), do: active_claim(w, area: area, text: text)

  def build(w) do
    base = claim_in(w, "building-solutions", "Roofs are built with a double membrane.")
    wall = claim_in(w, "building-solutions", "Walls use the double membrane of the roof.")
    site = claim_in(w, "projects", "The Ruzafa site uses the roof membrane wall.")
    link(w, wall, base)
    link(w, site, wall, :uses)

    change =
      propose(w, "pedro",
        area: "building-solutions",
        type: :change,
        about: base,
        text: "Roofs are built with a triple membrane."
      )

    fresh = propose(w, "pedro", area: "building-solutions", text: "Stairs have two handrails.")

    gap(w, "gap_answered",
      state: :proposed,
      proposal: fresh,
      requesters: ["pedro", "rosa"],
      count: 2
    )

    # something other than a person wrote it: its approval or rejection leaves an example in the guide
    stored = w.d.claims.get(w.d.scope, fresh)
    :ok = w.d.claims.save(tx(w.d), %{stored | origin: :import})

    refused = propose(w, "pedro", area: "building-solutions", text: "Doors open outwards.")
    gap(w, "gap_refused", state: :proposed, proposal: refused)

    renewable = claim_in(w, "building-solutions", "Ramps have a slope of six per cent.")
    ramp = claim_in(w, "projects", "The Ruzafa ramp has a slope of six per cent.")
    link(w, ramp, renewable)
    stale(w, ramp, renewable)

    kept = claim_in(w, "building-solutions", "Windows are triple glazed everywhere.")
    merged = claim_in(w, "building-solutions", "Every window has triple glazing.")
    frame = claim_in(w, "projects", "The Ruzafa windows use triple glazing.")
    link(w, frame, merged)
    link(w, merged, "client:ruzafa", :applies)
    duplicate(w, "dispute_twin", merged, kept)

    moving = claim_in(w, "projects", "Scaffolds are inspected every Monday.")
    :ok = w.d.questions.save(w.d.scope, moving, 1, ["When are scaffolds inspected?"])

    {:ok, %{proposal_id: move}} =
      MoveClaim.run(w.d, "marta", %{
        request_id: req(),
        id: moving,
        area: "building-solutions",
        reason: "It is a building solution."
      })

    doubted = claim_in(w, "building-solutions", "Gutters are cleaned twice a year.")
    gutter = claim_in(w, "projects", "The Ruzafa gutter is cleaned twice a year.")
    link(w, gutter, doubted)
    doubt = dispute(w, "pedro", id: doubted, type: :doubtful)

    first = claim_in(w, "building-solutions", "Lifts are serviced every month.")
    second = claim_in(w, "building-solutions", "Lifts are serviced every quarter.")
    lift = claim_in(w, "projects", "The Ruzafa lift follows the monthly service.")
    link(w, lift, first)
    clash = dispute(w, "pedro", id: first, against: second, type: :contradiction)

    gap(w, "gap_open", [])
    gap(w, "gap_predicted", state: :predicted, kind: :predicted, area: nil, requesters: [])

    %{
      base: base,
      wall: wall,
      site: site,
      change: change,
      fresh: fresh,
      refused: refused,
      renewable: renewable,
      ramp: ramp,
      kept: kept,
      merged: merged,
      frame: frame,
      moving: moving,
      move: move,
      doubted: doubted,
      gutter: gutter,
      doubt: doubt,
      first: first,
      second: second,
      lift: lift,
      clash: clash
    }
  end

  # what depends on `root` carries a cause of it, as after a cascade
  defp stale(w, claim, root) do
    stored = w.d.claims.get(w.d.scope, claim)
    cause = Tejente.Knowledge.Shared.Domain.SuspicionCause.new(root, :change, "v2")

    :ok =
      w.d.claims.save(tx(w.d), %{stored | state: :suspect, suspicion_causes: [cause]})
  end

  @doc "`{label, actor, command without request_id}` of each decision the world can take."
  def decisions(ids) do
    [
      {"approve a new claim", "ana", %{ids: [ids.fresh], action: :approve}},
      {"approve a change", "ana", %{ids: [ids.change], action: :approve}},
      {"approve a move", "ana", %{ids: [ids.move], action: :approve}},
      {"reject", "ana", %{ids: [ids.refused], action: :reject, reason: "Not so."}},
      {"renew", "ana", %{ids: [ids.renewable], action: :renew}},
      {"archive", "ana", %{ids: [ids.base], action: :archive, reason: "Obsolete."}},
      {"merge", "ana", %{ids: [ids.merged], action: :merge, merge_into: ids.kept}},
      {"dismiss a doubt", "ana", %{ids: [ids.doubt], action: :approve}},
      {"uphold a doubt", "ana", %{ids: [ids.doubt], action: :archive, reason: "Right."}},
      {"dismiss a contradiction", "ana", %{ids: [ids.clash], action: :approve}},
      {"uphold a contradiction", "ana", %{ids: [ids.clash], action: :archive, reason: "Right."}},
      {"close a gap", "ana",
       %{ids: ["gap_open"], action: :close_gap, close_reason: :not_applicable}},
      {"close a gap as a duplicate", "ana",
       %{ids: ["gap_open"], action: :close_gap, close_reason: :duplicate}},
      {"dismiss a prediction", "ana",
       %{ids: ["gap_predicted"], action: :close_gap, close_reason: :not_applicable}}
    ]
  end
end
