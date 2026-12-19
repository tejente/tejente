defmodule Tejente.Knowledge.LinkTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Graph.Application.Link

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @detail "Thermal bridge detail at the facade slab edge."

  defp base do
    w = setup()
    norm = active_claim(w, area: "regulations", text: @zone_b)
    wool = active_claim(w, area: "building-solutions", text: @wool)
    %{w: w, norm: norm, wool: wool}
  end

  defp link_of(%{d: d}, actor, cmd), do: Link.run(d, actor, Map.put(cmd, :request_id, req()))

  defp link!(w, actor, cmd) do
    {:ok, r} = link_of(w, actor, cmd)
    r
  end

  defp error(w, actor, cmd) do
    {:error, e} = link_of(w, actor, cmd)
    e
  end

  defp decide(%{d: d}, actor, cmd) do
    {:ok, r} = Decide.run(d, actor, Map.put(cmd, :request_id, req()))
    r
  end

  defp causes(w, id),
    do: Enum.map(claim(w, id).suspicion_causes, &Map.take(&1, [:root, :origin, :ref]))

  defp plain(causes), do: Enum.map(causes, &Map.take(&1, [:root, :origin, :ref]))

  describe "link" do
    test "LI1 creates the edge once; repeating it has no effect" do
      %{w: w, norm: norm, wool: wool} = base()

      assert link!(w, "ana", %{from: wool, to: norm, type: :depends_on}) ==
               %{created: true, inherited: []}

      assert link!(w, "ana", %{from: wool, to: norm, type: :depends_on}) ==
               %{created: false, inherited: []}

      assert db(w).edges == [%{from: wool, to: norm, type: :depends_on}]
      assert Enum.count(event_types(w), &(&1 == "LinkCreated")) == 1
    end

    test "LI2 rejects depends_on cycles, including indirect ones (invariant 8)" do
      %{w: w, norm: norm, wool: wool} = base()
      detail = active_claim(w, area: "building-solutions", text: @detail)
      link!(w, "ana", %{from: detail, to: wool, type: :depends_on})
      link!(w, "ana", %{from: wool, to: norm, type: :depends_on})

      assert error(w, "ana", %{from: norm, to: detail, type: :depends_on}).code == :cycle
    end

    test "LI3 accepts external nodes as source and validates their format" do
      %{w: w, wool: wool} = base()
      assert link!(w, "marta", %{from: "project:benimaclet", to: wool, type: :uses}).created

      assert error(w, "marta", %{from: "benimaclet", to: wool, type: :uses}).code ==
               :invalid_node
    end

    test "LI3 validates type and target" do
      %{w: w, norm: norm, wool: wool} = base()

      {:ok, proposed} =
        Propose.run(w.d, "pedro", cmd(area: "building-solutions", text: "Roof uses EPDM."))

      secret =
        active_claim(w, area: "projects", text: "Turia budget cap.", visibility: "role:partner")

      dup =
        active_claim(w,
          area: "building-solutions",
          text: "Mineral wool 8 cm for ventilated facades."
        )

      decide(w, "ana", %{ids: [dup], action: :merge, merge_into: wool})

      code = &error(w, "pedro", &1).code
      assert code.(%{from: wool, to: norm, type: :translates}) == :invalid_type
      assert code.(%{from: wool, to: wool, type: :uses}) == :invalid_link
      assert code.(%{from: wool, to: proposed.claim_id, type: :uses}) == :invalid_target
      assert code.(%{from: wool, to: secret, type: :uses}) == :not_found

      assert error(w, "pedro", %{from: norm, to: dup, type: :uses}).message =~
               "merged into #{wool}"
    end

    test "LI4 inherits the target's causes, propagates them downstream, and renewing the root clears all" do
      %{w: w, norm: norm, wool: wool} = base()
      detail = active_claim(w, area: "building-solutions", text: @detail)
      link!(w, "ana", %{from: wool, to: norm, type: :depends_on})

      active_claim(w,
        area: "regulations",
        type: :change,
        about: norm,
        text: "Zone B transmittance is 0.35."
      )

      assert claim(w, wool).state == :suspect
      link!(w, "marta", %{from: "project:benimaclet", to: detail, type: :uses})

      project =
        active_claim(w, area: "projects", text: "Benimaclet applies the slab-edge detail.")

      link!(w, "marta", %{from: project, to: detail, type: :uses})

      r = link!(w, "ana", %{from: detail, to: wool, type: :depends_on})

      cause = %{root: norm, origin: :change, ref: "v2"}
      assert plain(r.inherited) == [cause]
      assert claim(w, detail).state == :suspect
      assert causes(w, detail) == [cause]
      assert claim(w, project).state == :suspect
      assert causes(w, project) == [cause]
      assert delivered(w, "role:site-manager") != []

      decide(w, "luis", %{ids: [norm], action: :renew})

      assert Enum.map([wool, detail, project], &claim(w, &1).state) ==
               [:active, :active, :active]
    end

    test "LI4 inherits a dispute cause that the dispute's resolution clears" do
      %{w: w, norm: norm, wool: wool} = base()

      {:ok, d} =
        Dispute.run(w.d, "pedro", %{
          request_id: req(),
          id: norm,
          type: :doubtful,
          reason: "Revision 2026?"
        })

      r = link!(w, "ana", %{from: wool, to: norm, type: :depends_on})
      assert plain(r.inherited) == [%{root: norm, origin: :dispute, ref: d.dispute_id}]

      decide(w, "luis", %{ids: [d.dispute_id], action: :approve})
      assert %{state: :active, suspicion_causes: []} = claim(w, wool)
    end

    test "LI4 inherits an expiry cause from an expired target" do
      %{w: w, norm: norm, wool: wool} = base()
      :ok = w.d.claims.save(tx(w.d), %{claim(w, norm) | state: :expired})

      r = link!(w, "ana", %{from: wool, to: norm, type: :depends_on})
      assert plain(r.inherited) == [%{root: norm, origin: :expiry, ref: nil}]
    end

    test "LI4 applies links carry no causes (cascades do not follow them)" do
      %{w: w, norm: norm, wool: wool} = base()
      :ok = w.d.claims.save(tx(w.d), %{claim(w, norm) | state: :expired})

      r = link!(w, "ana", %{from: wool, to: norm, type: :applies})
      assert r == %{created: true, inherited: []}
      assert claim(w, wool).state == :active
    end
  end
end
