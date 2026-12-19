defmodule Tejente.Knowledge.WorkflowsTest do
  @moduledoc """
  WF1–WF8 (ADR-080): one workflow template per area, versions the owner approves with `decide`, in a
  world the test creates.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Pending.Application.Pending
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Workflows.Application.{Archive, Get, ListWorkflows, Propose, Revise}

  # The fixture studio plus an area only partners see, and one that keeps no e-mail addresses.
  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    guarded = %Area{
      id: "guarded",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, forbidden_data: ["email"])
    }

    Fixture.setup(areas: Fixture.areas() ++ [secret, guarded])
  end

  defp phases do
    [
      %{
        name: "Draft",
        responsible: %{agent_of: "pedro"},
        closes: "A draft offer",
        work_title: "Draft the offer for {case}",
        next: "Review"
      },
      %{
        name: "Review",
        responsible: %{role: "role:partner"},
        closes: "Is it good to send?",
        work_title: "Review the offer for {case}",
        requires_approval: true,
        branches: [%{answer: "yes", to: "Send"}, %{answer: "no", to: "Rework"}]
      },
      %{
        name: "Rework",
        responsible: %{agent_of: "pedro"},
        closes: "The fixes",
        work_title: "Rework the offer for {case}",
        blocked_exit: "Review",
        next: "Send"
      },
      %{
        name: "Send",
        responsible: %{person: "marta"},
        closes: "Sent to the client",
        work_title: "Send the offer to {case}",
        expected_time: "P2D"
      }
    ]
  end

  defp create(w, actor, fields \\ %{}) do
    Propose.run(
      w.d,
      actor,
      Map.merge(
        %{request_id: req(), area: "projects", name: "Proposals", phases: phases()},
        fields
      )
    )
  end

  defp create!(w, actor \\ "pedro", fields \\ %{}) do
    {:ok, created} = create(w, actor, fields)
    created
  end

  defp decide(w, actor, id, action, extra \\ %{}) do
    {:ok, %{results: [result]}} =
      Decide.run(w.d, actor, Map.merge(%{request_id: req(), ids: [id], action: action}, extra))

    result
  end

  defp approved!(w, actor \\ "pedro", fields \\ %{}) do
    created = create!(w, actor, fields)
    assert %{ok: true} = decide(w, "marta", created.version_id, :approve)
    created
  end

  defp revise(w, actor, id, fields) do
    Revise.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, fields))
  end

  defp get!(w, actor, id) do
    {:ok, view} = Get.run(w.d, actor, %{id: id})
    view
  end

  defp list!(w, actor, cmd \\ %{}) do
    {:ok, %{workflows: workflows}} = ListWorkflows.run(w.d, actor, cmd)
    workflows
  end

  defp code({:error, error}), do: error.code

  defp told(w, recipient),
    do: for(d <- Fixture.delivered(w, recipient), item <- d.notice.items, do: item.summary)

  describe "create and approval" do
    test "WF1 a create leaves a pending version that get does not serve as live" do
      w = world()
      created = create!(w)
      assert %{state: :proposed, version: 1, area: "projects"} = created

      for actor <- ["pedro", "marta"] do
        view = get!(w, actor, created.workflow_id)
        assert view.state == :proposed
        refute Map.has_key?(view, :phases)
        refute Map.has_key?(view, :version)
        assert view.pending.version == 1
        assert length(view.pending.phases) == 4
      end

      # it does not exist yet for who neither wrote it nor approves
      assert code(Get.run(w.d, "ana", %{id: created.workflow_id})) == :not_found
      assert list!(w, "ana") == []
    end

    test "WF1 once the owner approves it, get serves the four phases, the branch and version 1" do
      w = world()
      created = approved!(w)

      view = get!(w, "ana", created.workflow_id)
      assert %{state: :active, version: 1, name: "Proposals", owner: "role:partner"} = view
      assert Enum.map(view.phases, & &1.name) == ["Draft", "Review", "Rework", "Send"]

      assert Enum.at(view.phases, 1).branches ==
               [%{answer: "yes", to: "Send"}, %{answer: "no", to: "Rework"}]

      refute Map.has_key?(view, :pending)
      assert [%{id: id, version: 1, phases: 4, state: :active}] = list!(w, "ana")
      assert id == created.workflow_id
      assert "WorkflowProposed" in Fixture.event_types(w)
      assert "WorkflowApproved" in Fixture.event_types(w)

      # found by its area too: there is one
      assert {:ok, %{id: ^id}} = Get.run(w.d, "ana", %{area: "projects"})
    end

    test "WF1 the owner is told of the proposal and the author of the decision" do
      w = world()
      created = create!(w)
      assert Enum.any?(told(w, "role:partner"), &(&1 =~ created.workflow_id))
      decide(w, "marta", created.version_id, :approve)
      assert Enum.any?(told(w, "pedro"), &(&1 =~ "approved"))
    end

    test "WF1 repeating a requestId creates nothing again" do
      w = world()
      request = req()
      first = create!(w, "pedro", %{request_id: request})
      assert create!(w, "pedro", %{request_id: request}) == first
    end
  end

  describe "changes" do
    test "WF2 an update keeps the previous version live until the owner approves it" do
      w = world()
      %{workflow_id: id} = approved!(w)

      shorter = [%{hd(phases()) | next: nil}]
      assert {:ok, %{version: 2, version_id: v2}} = revise(w, "pedro", id, %{phases: shorter})

      view = get!(w, "pedro", id)
      assert view.version == 1
      assert length(view.phases) == 4
      assert view.pending.version == 2
      assert length(view.pending.phases) == 1
      # the change that waits is only for who wrote it and who approves
      refute Map.has_key?(get!(w, "ana", id), :pending)

      assert %{ok: true} = decide(w, "marta", v2, :approve)
      view = get!(w, "ana", id)
      assert view.version == 2
      assert view.name == "Proposals"
      assert length(view.phases) == 1
    end

    test "WF2 a rejection leaves the live version unchanged" do
      w = world()
      %{workflow_id: id} = approved!(w)
      before = get!(w, "ana", id)
      {:ok, %{version_id: v2}} = revise(w, "pedro", id, %{name: "Offers"})

      assert %{ok: false, error: %{code: :reason_required}} = decide(w, "marta", v2, :reject)
      assert %{ok: true} = decide(w, "marta", v2, :reject, %{reason: "Keep the name"})

      after_reject = get!(w, "ana", id)
      assert Map.delete(after_reject, :updated_at) == Map.delete(before, :updated_at)
      assert Enum.any?(told(w, "pedro"), &(&1 =~ "Keep the name"))
      # the number is not used again
      assert {:ok, %{version: 3}} = revise(w, "pedro", id, %{name: "Offers"})
    end

    test "WF2 only one version waits at a time, and what is not sent stays" do
      w = world()
      %{workflow_id: id} = approved!(w)
      {:ok, %{version_id: v2}} = revise(w, "pedro", id, %{description: "For offers"})

      assert {:error, error} = revise(w, "marta", id, %{name: "Other"})
      assert error.code == :pending_version_exists
      assert error.message =~ v2

      assert get!(w, "pedro", id).pending.name == "Proposals"
      assert code(revise(w, "pedro", id, %{})) == :invalid_input
    end

    test "WF2 a first version that is rejected closes the workflow and frees the area" do
      w = world()
      created = create!(w)

      assert %{ok: true} =
               decide(w, "marta", created.version_id, :reject, %{reason: "Not like this"})

      assert %{state: :rejected, reason: "Not like this"} =
               get!(w, "pedro", created.workflow_id)

      assert code(Get.run(w.d, "ana", %{id: created.workflow_id})) == :not_found

      assert code(revise(w, "pedro", created.workflow_id, %{name: "x"})) ==
               :invalid_transition

      assert {:ok, %{version: 1}} = create(w, "pedro")
    end
  end

  describe "validation" do
    test "WF3 a template that breaks a rule is refused naming the phase, on create and update" do
      w = world()

      for {bad, words} <- [
            {%{responsible: %{person: "nobody"}}, "nobody is not a member"},
            {%{responsible: %{agent_of: "agent:prices"}}, "agent:prices is not a person"},
            {%{responsible: %{role: "role:ghost"}}, "role:ghost does not exist"},
            {%{next: "Nowhere"}, ~s(unknown phase "Nowhere")}
          ] do
        [draft | rest] = phases()

        assert {:error, error} = create(w, "pedro", %{phases: [Map.merge(draft, bad) | rest]})
        assert error.code == :invalid_workflow
        assert error.message =~ ~s(Phase "Draft")
        assert error.message =~ words
      end

      assert list!(w, "marta") == []
    end

    test "WF3 texts carry nothing the area does not keep" do
      w = world()
      [draft | rest] = phases()
      bad = [%{draft | closes: "Send it to client@example.com"} | rest]

      assert code(create(w, "marta", %{area: "guarded", phases: bad})) == :forbidden_data
    end
  end

  describe "one per area" do
    test "WF4 a second workflow in the same area is refused, proposed or active" do
      w = world()
      created = create!(w)

      assert {:error, error} = create(w, "marta")
      assert error.code == :workflow_exists
      assert error.message =~ created.workflow_id

      decide(w, "marta", created.version_id, :approve)
      assert code(create(w, "pedro")) == :workflow_exists
      # another area takes its own
      assert {:ok, _} = create(w, "marta", %{area: "secret"})
    end
  end

  describe "visibility" do
    test "WF5 who does not see the area does not learn the workflow exists" do
      w = world()
      created = approved!(w, "marta", %{area: "secret"})

      missing = Get.run(w.d, "pedro", %{id: "workflow_999999"})
      hidden = Get.run(w.d, "pedro", %{id: created.workflow_id})
      assert code(hidden) == :not_found
      assert elem(hidden, 1).message =~ "not found"
      assert code(missing) == :not_found

      assert code(Get.run(w.d, "pedro", %{area: "secret"})) == :area_not_found
      assert code(ListWorkflows.run(w.d, "pedro", %{area: "secret"})) == :area_not_found
      assert code(ListWorkflows.run(w.d, "pedro", %{area: "no-such-area"})) == :area_not_found
      assert list!(w, "pedro") == []
      assert code(create(w, "pedro", %{area: "secret"})) == :area_not_found
      assert code(revise(w, "pedro", created.workflow_id, %{name: "x"})) == :not_found

      assert code(Archive.run(w.d, "pedro", archive_cmd(created.workflow_id))) == :not_found

      for id <- [created.version_id, "wfv_999999"] do
        assert %{ok: false, error: %{code: :not_found}} = decide(w, "pedro", id, :approve)
      end
    end
  end

  describe "who decides" do
    test "WF6 only the owner of the area approves, one version at a time" do
      w = world()
      created = create!(w)

      # the author sees it and may not decide
      assert %{ok: false, error: %{code: :forbidden}} =
               decide(w, "pedro", created.version_id, :approve)

      # who is neither does not know the version
      assert %{ok: false, error: %{code: :not_found}} =
               decide(w, "ana", created.version_id, :approve)

      assert {:error, %{code: :invalid_input}} =
               Decide.run(w.d, "marta", %{
                 request_id: req(),
                 ids: [created.version_id, "claim_1"],
                 action: :approve
               })

      assert %{ok: false, error: %{code: :invalid_action}} =
               decide(w, "marta", created.version_id, :renew)

      assert %{ok: true} = decide(w, "marta", created.version_id, :approve)

      assert %{ok: false, error: %{code: :invalid_transition}} =
               decide(w, "marta", created.version_id, :approve)
    end
  end

  defp archive_cmd(id), do: %{request_id: req(), id: id, reason: "We work differently now"}

  describe "archive" do
    test "WF7 only the owner archives, with a reason, and the area is free again" do
      w = world()
      %{workflow_id: id, version_id: version} = approved!(w)

      assert code(Archive.run(w.d, "pedro", archive_cmd(id))) == :forbidden

      assert code(Archive.run(w.d, "marta", %{request_id: req(), id: id, reason: " "})) ==
               :reason_required

      assert {:ok, %{state: :archived}} = Archive.run(w.d, "marta", archive_cmd(id))

      view = get!(w, "ana", id)
      assert view.state == :archived
      refute Map.has_key?(view, :phases)
      assert list!(w, "ana") == []
      assert [%{id: ^id}] = list!(w, "ana", %{archived: true})
      assert code(revise(w, "pedro", id, %{name: "x"})) == :invalid_transition

      assert %{ok: false, error: %{code: :invalid_transition}} =
               decide(w, "marta", version, :approve)

      assert {:ok, _} = create(w, "pedro")
      assert "WorkflowArchived" in Fixture.event_types(w)
    end

    test "WF5 an archived one shows the last approved name, never that of a version not approved" do
      # one change rejected before archiving, another still waiting when it is archived
      for reject? <- [true, false] do
        w = world()
        %{workflow_id: id} = approved!(w)
        {:ok, %{version_id: v2}} = revise(w, "pedro", id, %{name: "Never approved"})

        if reject?,
          do: assert(%{ok: true} = decide(w, "marta", v2, :reject, %{reason: "No"}))

        assert {:ok, _} = Archive.run(w.d, "marta", archive_cmd(id))

        view = get!(w, "ana", id)
        assert view.name == "Proposals"
        refute inspect(view) =~ "Never approved"
        assert [%{name: "Proposals"}] = list!(w, "ana", %{archived: true})
      end
    end

    test "WF5 a workflow closed without an approved version exists only for author and approver" do
      w = world()
      created = create!(w)
      assert {:ok, _} = Archive.run(w.d, "marta", archive_cmd(created.workflow_id))

      assert code(Get.run(w.d, "ana", %{id: created.workflow_id})) == :not_found
      assert list!(w, "ana", %{archived: true}) == []
      assert get!(w, "pedro", created.workflow_id).name == "Proposals"
    end

    test "WF7 the version that waited of an archived one is no longer decided" do
      w = world()
      created = create!(w)
      assert {:ok, _} = Archive.run(w.d, "marta", archive_cmd(created.workflow_id))

      assert %{ok: false, error: %{code: :invalid_transition}} =
               decide(w, "marta", created.version_id, :approve)
    end
  end

  describe "pending" do
    defp pending(w, actor) do
      {:ok, result} =
        Pending.run(w.d, actor, %{}, %{permissions: ["knowledge.workflow.read"]})

      Enum.flat_map(result.groups, & &1.items)
    end

    test "WF8 the owner has a pending decision until the version is decided" do
      w = world()
      created = create!(w)

      assert [%{type: :workflow, id: id, area: "projects"} = item] = pending(w, "marta")
      assert id == created.version_id
      assert item.summary =~ "Proposals"
      assert item.closes_with.tool == "decide"
      assert item.closes_with.arguments == %{"ids" => [id], "action" => "approve"}
      assert pending(w, "pedro") == []

      decide(w, "marta", created.version_id, :approve)
      assert pending(w, "marta") == []
    end
  end
end
