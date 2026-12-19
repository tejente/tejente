defmodule Tejente.Knowledge.AreaRetirementTest do
  # AR4, AR6: the core answers whether an area being retired is empty.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Shared.Application.AreaUsage
  alias Tejente.Knowledge.Shared.Infrastructure.AreaRetirementSubscriber
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.KnowledgeContracts.{AreaRetirementConfirmed, AreaRetirementRejected}
  alias Tejente.NetworksContracts.AreaRetirementRequested

  defp request(area),
    do: %AreaRetirementRequested{network_id: Fixture.network(), area_id: area, actor_id: "ana"}

  defp answer(w, area) do
    test = self()

    :ok =
      AreaRetirementSubscriber.handle(request(area), w.d, fn events ->
        send(test, {:published, events})
        :ok
      end)

    assert_received {:published, [answer]}
    answer
  end

  test "AR4 an empty area is confirmed" do
    w = Fixture.setup()
    assert %{empty?: true, claims: 0} = AreaUsage.run(w.d, "projects")

    assert %AreaRetirementConfirmed{network_id: "acme", area_id: "projects"} =
             answer(w, "projects")
  end

  test "AR6 claims in any state block it, and the answer carries counts only" do
    w = Fixture.setup()
    active_claim(w, area: "projects", text: "The Benimaclet site opens at 7:30.")
    queued = Fixture.cmd(area: "building-solutions", text: "Facades use 8 cm of wool.")

    {:ok, %{status: :queued}} =
      Tejente.Knowledge.Claims.Application.Propose.run(w.d, "pedro", queued)

    assert %AreaRetirementRejected{counts: %{"claims" => 1, "proposals" => 0}} =
             answer(w, "projects")

    assert %AreaRetirementRejected{counts: %{"claims" => 1, "proposals" => 1}} =
             answer(w, "building-solutions")

    refute inspect(answer(w, "projects")) =~ "Benimaclet"
  end

  test "AR6 an open gap, an open dispute and a running import each block it" do
    w = Fixture.setup()
    claim = active_claim(w, area: "projects", text: "The Benimaclet site opens at 7:30.")

    {:ok, _} =
      Dispute.run(w.d, "pedro", %{
        request_id: req(),
        id: claim,
        type: :doubtful,
        reason: "Not any more."
      })

    assert %{disputes: 1} = AreaUsage.run(w.d, "projects")

    {:ok, %{gap_id: _}} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: "Who holds the keys?",
        suggested_area: "regulations"
      })

    assert %{gaps: 1, empty?: false} = AreaUsage.run(w.d, "regulations")

    {:ok, %{status: :queued}} =
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: "building-solutions",
        source: %{
          location: "drive://a",
          file: %{content: "x", name: "a.txt", media_type: "text/plain"}
        }
      })

    assert %{imports: 1, empty?: false} = AreaUsage.run(w.d, "building-solutions")
  end

  test "AR6 hidden claims still block: the count does not depend on who asks" do
    w = Fixture.setup()

    active_claim(w,
      area: "projects",
      text: "Partners agreed a secret bid.",
      visibility: "role:partner"
    )

    assert %{claims: 1, empty?: false} = AreaUsage.run(w.d, "projects")
  end
end
