defmodule Tejente.Knowledge.IsolationTest do
  # ADR-031: networks never see or touch each other's data (core part, on the
  # in-memory adapters; the database barriers are tested in B3).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.History.Application.{History, Trace}
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Search.Application.{Explore, Search}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Shared.Infrastructure.NetworkStatusSubscriber
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.InMemory
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}
  alias Tejente.NetworksContracts.{NetworkDeleted, NetworkResumed, NetworkSuspended}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  @sales "Sales visits are booked through the CRM calendar."

  # acme and globex: the same area ids (plus an open `sales` area); globex has
  # its own people, so luis of acme does not exist there.
  defp sales, do: %Area{id: "sales", owner: "role:partner", policy: policy(level: :open)}

  defp two_networks do
    w = Tejente.Knowledge.Test.Fixture.setup(areas: areas() ++ [sales()])

    Env.add_network(w.env, "globex", %{
      areas: areas() ++ [sales()],
      actors: [
        %{id: "gina", kind: :person, roles: ["role:partner"]},
        %{id: "pedro", kind: :person, roles: ["role:employee"]}
      ]
    })

    %{acme: w.d, globex: InMemory.deps(w.env, "globex"), env: w.env}
  end

  defp propose!(d, actor, area, text) do
    {:ok, %{claim_id: id}} = Propose.run(d, actor, cmd(area: area, text: text))
    id
  end

  defp claims_of(d), do: d.scope |> Env.db() |> Map.fetch!(:claims) |> OMap.values()

  defp suspended(w),
    do: NetworkStatusSubscriber.handle(%NetworkSuspended{network_id: "acme"}, w.d)

  describe "network status (TN5)" do
    test "TN5 a suspended network rejects writes and allows reads" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      :ok = suspended(w)

      writes = [
        Propose.run(w.d, "marta", cmd(area: "projects", text: "Benimaclet uses 10 cm wool.")),
        Decide.run(w.d, "ana", %{request_id: req(), ids: [wool], action: :renew}),
        Dispute.run(w.d, "pedro", %{request_id: req(), id: wool, type: :doubtful, reason: "6 cm."}),
        Link.run(w.d, "marta", %{
          request_id: req(),
          from: "project:benimaclet",
          to: wool,
          type: :uses
        }),
        ReportGap.run(w.d, "pedro", %{request_id: req(), question: "Which supplier?"}),
        Subscribe.run(w.d, "pedro", %{request_id: req(), target: %{claim: wool}}),
        Ingest.run(w.d, "marta", %{
          request_id: req(),
          area: "projects",
          source: %{location: "drive://x.txt"}
        })
      ]

      for result <- writes, do: assert({:error, %{code: :network_suspended}} = result)

      assert {:ok, %{results: [%{id: ^wool}]}} = Search.run(w.d, "pedro", %{question: @wool})
      assert {:ok, %{nodes: []}} = Trace.run(w.d, "pedro", %{id: wool})
      assert {:ok, %{entries: [_ | _]}} = History.run(w.d, "pedro", %{id: wool})
      # suggestions are read-only too: no predicted gap is saved
      {:ok, _} = Search.run(w.d, "pedro", %{question: "Who signs the final certificate?"})
      {:ok, _} = Search.run(w.d, "ana", %{question: "Who signs the final certificate?"})
      assert {:ok, %{items: [item]}} = Explore.run(w.d, "ana", %{mode: :likely_gaps})
      refute Map.has_key?(item, :gap_id)

      # resumed: writes again; a late "suspended" after deletion changes nothing
      :ok = NetworkStatusSubscriber.handle(%NetworkResumed{network_id: "acme"}, w.d)

      assert {:ok, %{status: :published}} =
               Propose.run(
                 w.d,
                 "marta",
                 cmd(area: "projects", text: "Benimaclet uses 10 cm wool.")
               )

      :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: "acme"}, w.d)
      :ok = suspended(w)
      assert {:error, %{code: :not_found}} = Search.run(w.d, "pedro", %{question: @wool})
    end
  end

  describe "isolation between networks (ADR-031)" do
    test "TN1 propose in acme/sales and globex/sales creates two independent claims" do
      n = two_networks()
      acme = propose!(n.acme, "marta", "sales", @sales)
      globex = propose!(n.globex, "gina", "sales", @sales)

      assert acme != globex
      assert Enum.map(claims_of(n.acme), &{&1.id, &1.area}) == [{acme, "sales"}]
      assert Enum.map(claims_of(n.globex), &{&1.id, &1.area}) == [{globex, "sales"}]

      # identical ids stay apart too
      for {d, text} <- [{n.acme, "Acme text"}, {n.globex, "Globex text"}] do
        :ok = d.claims.save(tx(d), %{hd(claims_of(d)) | id: "claim_same", text: text})
      end

      assert n.acme.claims.get(n.acme.scope, "claim_same").text == "Acme text"
      assert n.globex.claims.get(n.globex.scope, "claim_same").text == "Globex text"
    end

    test "TN2 search, explore, trace and history never return data of another network" do
      n = two_networks()
      globex = propose!(n.globex, "gina", "sales", @sales)
      {:ok, _} = Search.run(n.globex, "pedro", %{question: "Who books the sales visits?"})

      # globex's usage log never reaches acme's suggestions
      assert {:ok, %{items: []}} = Explore.run(n.acme, "marta", %{mode: :popular})
      assert {:ok, %{items: []}} = Explore.run(n.acme, "marta", %{mode: :likely_gaps})
      assert {:ok, %{results: []}} = Search.run(n.acme, "pedro", %{question: @sales})
      assert {:error, %{code: :not_found}} = Trace.run(n.acme, "marta", %{id: globex})
      assert {:error, %{code: :not_found}} = History.run(n.acme, "marta", %{id: globex})
      assert {:ok, %{entries: []}} = History.run(n.acme, "marta", %{area: "sales"})
    end

    test "TN3 link, dispute and subscribe across networks are rejected with :not_found" do
      n = two_networks()
      acme = propose!(n.acme, "marta", "sales", @sales)
      globex = propose!(n.globex, "gina", "sales", "Globex sales visits use paper diaries.")

      assert {:error, %{code: :not_found}} =
               Link.run(n.acme, "marta", %{
                 request_id: req(),
                 from: acme,
                 to: globex,
                 type: :depends_on
               })

      assert {:error, %{code: :not_found}} =
               Dispute.run(n.acme, "pedro", %{
                 request_id: req(),
                 id: globex,
                 type: :doubtful,
                 reason: "x"
               })

      assert {:error, %{code: :not_found}} =
               Subscribe.run(n.acme, "pedro", %{request_id: req(), target: %{claim: globex}})

      assert n.globex.claims.get(n.globex.scope, globex).state == :active
    end

    test "TN4 an actor of acme with a globex context is rejected" do
      n = two_networks()

      assert {:error, %{code: :unknown_actor}} =
               Propose.run(n.globex, "luis", cmd(area: "sales", text: @sales))

      assert {:error, %{code: :unknown_actor}} =
               Search.run(n.globex, "luis", %{question: @sales})

      assert claims_of(n.globex) == []
    end
  end
end
