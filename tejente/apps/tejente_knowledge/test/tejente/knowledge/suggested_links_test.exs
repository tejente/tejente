defmodule Tejente.Knowledge.SuggestedLinksTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @detail "Thermal bridge detail at the facade slab edge."

  defp base do
    w = setup()

    %{
      w: w,
      norm: active_claim(w, area: "regulations", text: @zone_b),
      wool: active_claim(w, area: "building-solutions", text: @wool)
    }
  end

  # A proposal in a reviewed area that carries `links` as its pending links.
  defp propose_with(%{d: d}, links) do
    {:ok, r} =
      Propose.run(
        d,
        "pedro",
        cmd(area: "building-solutions", text: @detail),
        %{pending_links: links}
      )

    assert r.status == :queued
    r.claim_id
  end

  defp approve(%{d: d}, id) do
    {:ok, r} = Decide.run(d, "ana", %{request_id: req(), ids: [id], action: :approve})
    assert [%{ok: true}] = r.results
    r
  end

  defp edges_of(w, id), do: Enum.filter(db(w).edges, &(&1.from == id))

  describe "suggested links at approval (IN15)" do
    test "IN15 a typed pending link becomes an edge of its own type, a bare id stays depends_on" do
      %{w: w, norm: norm, wool: wool} = base()
      id = propose_with(w, [%{to: norm, type: :uses}, wool])
      approve(w, id)

      assert %{from: id, to: norm, type: :uses} in db(w).edges
      assert %{from: id, to: wool, type: :depends_on} in db(w).edges
      assert "LinkCreated" in event_types(w)
    end

    test "IN15 a link whose target is no longer active is skipped and the approval goes ahead" do
      %{w: w, norm: norm, wool: wool} = base()
      id = propose_with(w, [%{to: norm, type: :depends_on}, %{to: wool, type: :uses}])

      gone = claim(w, norm)
      :ok = w.d.claims.save(tx(w.d), %{gone | state: :archived})

      approve(w, id)

      assert claim(w, id).state == :active
      assert edges_of(w, id) == [%{from: id, to: wool, type: :uses}]
    end

    test "IN15 a depends_on link that would close a cycle is skipped" do
      %{w: w, norm: norm, wool: wool} = base()
      id = propose_with(w, [%{to: norm, type: :depends_on}, %{to: wool, type: :depends_on}])
      # While the proposal waits, the norm comes to rely on it: the suggested link would loop.
      link(w, norm, id)

      approve(w, id)

      assert claim(w, id).state == :active
      assert edges_of(w, id) == [%{from: id, to: wool, type: :depends_on}]
    end

    test "IN16 a link to a suspect claim is created and the new claim inherits the doubt" do
      %{w: w, norm: norm, wool: wool} = base()
      id = propose_with(w, [%{to: norm, type: :depends_on}, %{to: wool, type: :uses}])

      doubtful = Claim.add_suspicion(claim(w, norm), SuspicionCause.new(norm, :source_changed))
      :ok = w.d.claims.save(tx(w.d), doubtful)

      approve(w, id)

      assert %{from: id, to: norm, type: :depends_on} in db(w).edges
      assert %{from: id, to: wool, type: :uses} in db(w).edges
      assert [%{root: ^norm, origin: :source_changed}] = claim(w, id).suspicion_causes
      assert claim(w, id).state == :suspect
    end

    test "IN15 a uses link is not a cycle even when the target already points back" do
      %{w: w, norm: norm} = base()
      id = propose_with(w, [%{to: norm, type: :uses}])
      link(w, norm, id)

      approve(w, id)

      assert %{from: id, to: norm, type: :uses} in db(w).edges
    end
  end
end
