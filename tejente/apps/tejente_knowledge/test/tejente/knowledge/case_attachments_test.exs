defmodule Tejente.Knowledge.CaseAttachmentsTest do
  @moduledoc """
  WF19, WF69–WF76 (ADR-132): works, gaps and entities hang from a case, what hangs is seen by each reader as
  they may, and it can be taken off. In a world the test creates.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{Attach, Cancel, Detach, Get, Start, Upgrade}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Delete, Merge}
  alias Tejente.Knowledge.Follows.Domain.Events, as: FollowEvents
  alias Tejente.Knowledge.History.Application.ListEvents
  alias Tejente.Knowledge.Shared.Application.Routing
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.{Propose, Revise}

  # `secret` is read by the partners alone; `projects`, where the case is, by everybody
  defp world(delegations \\ []) do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    areas =
      Enum.map(Fixture.areas(), fn
        %{id: "projects"} = a -> %{a | policy: %{a.policy | delegations: delegations}}
        a -> a
      end)

    w = Fixture.setup(areas: areas ++ [secret])
    Enum.each(["projects", "secret"], &declare!(w, &1))
    workflow!(w)
    w
  end

  defp declare!(w, area) do
    {:ok, _} =
      DeclareType.run(w.d, "marta", %{
        request_id: req(),
        area: area,
        name: "client",
        kind: :generic
      })
  end

  defp workflow!(w) do
    {:ok, created} =
      Propose.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "Offers",
        phases: [
          %{
            name: "Draft",
            responsible: %{person: "pedro"},
            closes: "c",
            work_title: "Draft {case}"
          }
        ]
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [created.version_id], action: :approve})
  end

  defp next_version!(w, case_id) do
    %{workflow_id: workflow} = w.d.cases.get(w.d.scope, case_id)

    {:ok, revised} =
      Revise.run(w.d, "marta", %{request_id: req(), id: workflow, description: "Second version."})

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [revised.version_id], action: :approve})
  end

  defp start!(w, who \\ "marta") do
    {:ok, started} = Start.run(w.d, who, %{request_id: req(), area: "projects", name: "Acme"})
    started
  end

  # ── the things that hang ────────────────────────────────────────────────────

  defp save(w, store, value) do
    :ok = Map.fetch!(w.d, store).save(Fixture.tx(w.d), value)
    value.id
  end

  defp work!(w, area, title) do
    {:ok, %{work_id: id}} =
      Works.Create.run(w.d, "marta", %{request_id: req(), area: area, title: title})

    id
  end

  defp gap!(w, id, area, question),
    do: save(w, :gaps, Helpers.gap(id, area: area, question: question))

  defp entity!(w, area, name) do
    {:ok, %{entity_id: id}} =
      Create.run(w.d, "marta", %{request_id: req(), area: area, type: "client", name: name})

    id
  end

  defp pointer!(w, id, area, destination, name),
    do:
      save(
        w,
        :pointers,
        Helpers.pointer(id, area: area, destination: destination, name: name, state: :active)
      )

  defp merge!(w, from, into) do
    {:ok, _} =
      Merge.run(w.d, "marta", %{request_id: req(), from: from, into: into, reason: "Same."})
  end

  # ── what is done to the case ────────────────────────────────────────────────

  defp attach(w, who, case_id, type, id, request \\ nil),
    do:
      Attach.run(w.d, who, %{
        request_id: request || req(),
        id: case_id,
        target: %{type: type, id: id}
      })

  defp attach!(w, who, case_id, type, id) do
    {:ok, result} = attach(w, who, case_id, type, id)
    result
  end

  defp detach(w, who, case_id, type, id, request \\ nil),
    do:
      Detach.run(w.d, who, %{
        request_id: request || req(),
        id: case_id,
        target: %{type: type, id: id}
      })

  defp detach!(w, who, case_id, type, id) do
    {:ok, result} = detach(w, who, case_id, type, id)
    result
  end

  defp case!(w, who, id, cmd \\ %{}) do
    {:ok, found} = Get.run(w.d, who, Map.put(cmd, :id, id))
    found
  end

  defp stored(w, id), do: w.d.cases.get(w.d.scope, id)

  defp shown(w, who, case_id),
    do: Enum.map(case!(w, who, case_id).attachments, &{&1.type, &1.id})

  defp moves(w, who, case_id),
    do:
      for(
        %{kind: kind, detail: d} <- case!(w, who, case_id).history,
        kind in [:attached, :detached],
        do: {kind, d.type, d.id}
      )

  defp events(w, type),
    do: for(%{event: %{type: ^type} = e} <- w.d.events.read_after(w.d.scope, 0, 1000), do: e)

  # one visible and one hidden thing of each new kind: pedro sees the first of each, marta both
  defp things(w) do
    %{
      work: {work!(w, "projects", "Call the client"), work!(w, "secret", "Fire the client")},
      gap:
        {gap!(w, "gap_seen", "projects", "Who signs?"),
         gap!(w, "gap_hidden", "secret", "What margin?")},
      entity: {entity!(w, "projects", "Lumen"), entity!(w, "secret", "Umbra")}
    }
  end

  describe "case-attach of works, gaps and entities" do
    test "WF69 hangs each of them once, also when the call is repeated" do
      w = world()
      %{case_id: id} = start!(w)
      things = things(w)

      for {type, {thing, _hidden}} <- things do
        request = req()
        assert {:ok, %{attached: true}} = attach(w, "pedro", id, type, thing, request)
        assert {:ok, %{attached: true}} = attach(w, "pedro", id, type, thing, request)
        assert {:ok, %{attached: false}} = attach(w, "pedro", id, type, thing)
      end

      assert Enum.sort(shown(w, "pedro", id)) ==
               Enum.sort(for {type, {thing, _}} <- things, do: {type, thing})

      assert length(stored(w, id).attachments) == 3
      assert length(events(w, "CaseAttached")) == 3
    end

    test "WF69 a gap without area is seen by everybody in the network" do
      w = world()
      %{case_id: id} = start!(w)
      gap = gap!(w, "gap_loose", nil, "Where is it?")

      assert %{attached: true} = attach!(w, "pedro", id, :gap, gap)
      assert {:gap, gap} in shown(w, "pedro", id)
    end

    test "WF69 hidden and missing targets get the same answer, shape included" do
      w = world()
      %{case_id: id} = start!(w)

      for {type, {_seen, hidden}} <- things(w) do
        assert {:error, hidden_error} = attach(w, "pedro", id, type, hidden)
        assert {:error, missing_error} = attach(w, "pedro", id, type, "#{type}_nope")

        assert hidden_error.code == :link_not_found
        assert missing_error.code == :link_not_found
        assert hidden_error.message == "#{type} #{hidden} not found"
        assert missing_error.message == "#{type} #{type}_nope not found"
        assert hidden_error.details == missing_error.details
      end

      assert stored(w, id).attachments == []
    end

    test "WF70 a phase work of the same case is refused, one of another case is accepted" do
      w = world()
      one = start!(w)
      other = start!(w)

      assert {:error, %{code: :invalid_input, message: message}} =
               attach(w, "pedro", one.case_id, :work, one.work_id)

      assert message =~ "already in the case"
      assert stored(w, one.case_id).attachments == []

      assert %{attached: true} = attach!(w, "pedro", one.case_id, :work, other.work_id)
      assert {:work, other.work_id} in shown(w, "pedro", one.case_id)
    end
  end

  describe "what each reader gets" do
    test "WF71 only what they see, in the attachments and in the history" do
      w = world()
      %{case_id: id} = start!(w)
      things = things(w)

      for {type, {seen, hidden}} <- things, thing <- [seen, hidden] do
        attach!(w, "marta", id, type, thing)
        detach!(w, "marta", id, type, thing)
        attach!(w, "marta", id, type, thing)
      end

      seen = for {type, {thing, _}} <- things, do: {type, thing}
      hidden = for {type, {_, thing}} <- things, do: {type, thing}

      assert Enum.sort(shown(w, "marta", id)) == Enum.sort(seen ++ hidden)
      assert Enum.sort(shown(w, "pedro", id)) == Enum.sort(seen)

      for {type, thing} <- seen do
        of = for {kind, ^type, ^thing} <- moves(w, "pedro", id), do: kind
        assert of == [:attached, :detached, :attached]
      end

      assert length(moves(w, "pedro", id)) == 9
      assert length(moves(w, "marta", id)) == 18

      titled = case!(w, "pedro", id, %{with_titles: types(), with_history_titles: true})
      text = inspect(titled, limit: :infinity, printable_limit: :infinity)

      for {_type, thing} <- hidden, do: refute(text =~ thing)
      for word <- ["Fire the client", "What margin?", "Umbra"], do: refute(text =~ word)
    end

    test "WF72 titles and states are given only for the types asked, those the key may read" do
      w = world()
      %{case_id: id} = start!(w)
      %{work: {work, _}, gap: {gap, _}, entity: {entity, _}} = things(w)
      claim = Fixture.active_claim(w, area: "projects", text: "The offer has a discount.")
      pointer = pointer!(w, "ptr_1", "projects", entity, "Balance")

      for {type, thing} <- [work: work, gap: gap, entity: entity, claim: claim, pointer: pointer],
          do: attach!(w, "pedro", id, type, thing)

      titles = fn asked ->
        w
        |> case!("pedro", id, %{with_titles: asked})
        |> Map.fetch!(:attachments)
        |> Map.new(&{&1.type, {&1[:title], &1[:state]}})
      end

      assert titles.(types()) == %{
               work: {"Call the client", :open},
               gap: {"Who signs?", :open},
               entity: {"Lumen", nil},
               claim: {"The offer has a discount.", nil},
               pointer: {"Balance", nil}
             }

      for type <- [:work, :gap, :entity, :claim, :pointer] do
        given = titles.(types() -- [type])
        assert given[type] == {nil, nil}
        assert Enum.count(given, fn {_, {title, _}} -> title end) == 4
      end

      # none asked, none given: the history carries no title unless the screen asks for it
      assert Enum.all?(Map.values(titles.([])), &(&1 == {nil, nil}))

      history = case!(w, "pedro", id, %{with_titles: types()}).history
      refute Enum.any?(history, &match?(%{detail: %{title: _}}, &1))

      history = case!(w, "pedro", id, %{with_titles: types(), with_history_titles: true}).history

      assert Enum.any?(
               history,
               &match?(%{kind: :attached, detail: %{title: "Call the client"}}, &1)
             )
    end
  end

  describe "merged and deleted entities" do
    test "WF73 a merged entity is the survivor, once, also when both hung" do
      w = world()
      %{case_id: id} = start!(w)
      old = entity!(w, "projects", "Lumen SL")
      new = entity!(w, "projects", "Lumen")
      attach!(w, "pedro", id, :entity, old)
      attach!(w, "pedro", id, :entity, new)
      merge!(w, old, new)

      assert shown(w, "pedro", id) == [{:entity, new}]

      assert [%{title: "Lumen"}] =
               case!(w, "pedro", id, %{with_titles: [:entity]}).attachments

      assert Enum.all?(moves(w, "pedro", id), &(&1 == {:attached, :entity, new}))
      # hung as either, it already hangs
      assert %{attached: false} = attach!(w, "pedro", id, :entity, old)
    end

    test "WF73 the survivor of what hung already hangs: it takes no second place" do
      w = world()
      %{case_id: id} = start!(w)
      old = entity!(w, "projects", "Lumen SL")
      new = entity!(w, "projects", "Lumen")
      attach!(w, "pedro", id, :entity, old)
      merge!(w, old, new)

      assert %{attached: false} = attach!(w, "pedro", id, :entity, new)
      assert %{attached: false} = attach!(w, "pedro", id, :entity, old)
      assert [%{type: :entity, id: ^old}] = stored(w, id).attachments
    end

    test "WF73 attaching a merged one hangs the survivor, also through a chain of merges" do
      w = world()
      %{case_id: id} = start!(w)
      [a, b, c] = Enum.map(["Alfa Uno", "Beta Dos", "Gamma Tres"], &entity!(w, "projects", &1))
      merge!(w, a, b)
      merge!(w, b, c)

      assert %{attached: true} = attach!(w, "pedro", id, :entity, a)
      assert [%{type: :entity, id: ^c}] = stored(w, id).attachments
    end

    test "WF73 one that hung before it was merged away is detached by either id" do
      for by <- [:old, :new] do
        w = world()
        %{case_id: id} = start!(w)
        old = entity!(w, "projects", "Lumen SL")
        new = entity!(w, "projects", "Lumen")
        attach!(w, "pedro", id, :entity, old)
        attach!(w, "pedro", id, :entity, new)
        merge!(w, old, new)

        asked = if by == :old, do: old, else: new
        assert %{detached: true} = detach!(w, "pedro", id, :entity, asked)

        assert stored(w, id).attachments == []
        assert shown(w, "pedro", id) == []
        assert {:detached, :entity, new} == List.last(moves(w, "pedro", id))
        assert [%{data: %{type: :entity, target_id: ^new}}] = events(w, "CaseDetached")
      end
    end

    test "WF73 a deleted one is not shown, its name is nowhere and it is not found" do
      w = world()
      %{case_id: id} = start!(w)
      entity = entity!(w, "projects", "Zurbaran Ltd")
      attach!(w, "pedro", id, :entity, entity)

      {:ok, _} = Delete.run(w.d, "marta", %{request_id: req(), id: entity, reason: "Asked."})

      found = case!(w, "marta", id, %{with_titles: types(), with_history_titles: true})
      assert found.attachments == []
      refute inspect(found, limit: :infinity) =~ "Zurbaran"
      refute inspect(stored(w, id), limit: :infinity) =~ "Zurbaran"
      # the case keeps the id only
      assert [%{type: :entity, id: ^entity}] = stored(w, id).attachments

      assert {:error, %{code: :link_not_found}} = detach(w, "marta", id, :entity, entity)
      assert {:error, %{code: :link_not_found}} = attach(w, "marta", id, :entity, entity)
    end
  end

  describe "case-detach" do
    test "WF74 who hung it takes it off, and the history and the event say so" do
      w = world()
      %{case_id: id} = start!(w)

      for {type, {thing, _}} <- things(w) do
        attach!(w, "pedro", id, type, thing)
        request = req()
        assert {:ok, %{detached: true}} = detach(w, "pedro", id, type, thing, request)
        # the same request answers the same
        assert {:ok, %{detached: true}} = detach(w, "pedro", id, type, thing, request)
        assert {:detached, type, thing} == List.last(moves(w, "pedro", id))
      end

      assert stored(w, id).attachments == []
      assert length(events(w, "CaseDetached")) == 3
    end

    test "WF74 who decides in the area takes off what another hung" do
      w = world()
      %{case_id: id} = start!(w)
      %{work: {work, _}} = things(w)
      attach!(w, "pedro", id, :work, work)

      assert %{detached: true} = detach!(w, "marta", id, :work, work)
      assert stored(w, id).attachments == []
    end

    test "WF74 a delegate of the approval takes it off too" do
      w = world([%{to: "ana", actions: ["approve"]}])
      %{case_id: id} = start!(w)
      %{work: {work, _}} = things(w)
      attach!(w, "pedro", id, :work, work)

      assert %{detached: true} = detach!(w, "ana", id, :work, work)
    end

    test "WF74 anybody else is forbidden, also who started the case" do
      w = world()
      %{case_id: id} = start!(w, "pedro")
      %{work: {work, _}} = things(w)
      attach!(w, "ana", id, :work, work)

      assert {:error, %{code: :forbidden}} = detach(w, "pedro", id, :work, work)
      assert {:error, %{code: :forbidden}} = detach(w, "rosa", id, :work, work)
      assert [_] = stored(w, id).attachments
      assert events(w, "CaseDetached") == []
    end

    test "WF74 with both merged entities hung, who hung only one of them is forbidden" do
      w = world()
      %{case_id: id} = start!(w)
      old = entity!(w, "projects", "Lumen SL")
      new = entity!(w, "projects", "Lumen")
      attach!(w, "pedro", id, :entity, old)
      attach!(w, "ana", id, :entity, new)
      merge!(w, old, new)

      assert {:error, %{code: :forbidden}} = detach(w, "pedro", id, :entity, new)
      assert {:error, %{code: :forbidden}} = detach(w, "ana", id, :entity, new)
      assert %{detached: true} = detach!(w, "marta", id, :entity, old)
      assert stored(w, id).attachments == []
    end

    test "WF74 what hangs with no person known is taken off only by who decides" do
      w = world()
      %{case_id: id} = start!(w)
      %{work: {work, _}} = things(w)
      attach!(w, "pedro", id, :work, work)

      stored = stored(w, id)
      unknown = %{stored | attachments: Enum.map(stored.attachments, &Map.delete(&1, :by))}
      :ok = w.d.cases.save(Fixture.tx(w.d), unknown)

      assert {:error, %{code: :forbidden}} = detach(w, "pedro", id, :work, work)
      assert [{:work, ^work}] = shown(w, "pedro", id)
      assert %{detached: true} = detach!(w, "marta", id, :work, work)
    end

    test "WF75 what does not hang and what the actor does not see answer alike" do
      w = world()
      %{case_id: id} = start!(w)

      for {type, {seen, hidden}} <- things(w) do
        attach!(w, "marta", id, type, hidden)

        # hidden and hung, seen and not hung, missing: one answer, and never `forbidden`
        for who <- ["pedro", "ana"], thing <- [hidden, seen, "#{type}_nope"] do
          assert {:error, error} = detach(w, who, id, type, thing)
          assert error.code == :link_not_found
          assert error.message == "#{type} #{thing} not found"
          assert error.details == %{}
        end
      end

      assert length(stored(w, id).attachments) == 3
      assert events(w, "CaseDetached") == []
    end

    test "WF74 a done or cancelled case is refused" do
      w = world()
      %{work: {work, _}} = things(w)

      done = start!(w)
      attach!(w, "pedro", done.case_id, :work, work)

      {:ok, _} =
        Works.Close.run(
          w.d,
          "pedro",
          %{request_id: req(), id: done.work_id, outcome: :done, reason: "Ready."},
          %{key: "pedro", key_id: "pedro", available: ["pedro"]}
        )

      cancelled = start!(w)
      attach!(w, "pedro", cancelled.case_id, :work, work)

      {:ok, _} =
        Cancel.run(w.d, "marta", %{request_id: req(), id: cancelled.case_id, reason: "No."})

      for %{case_id: id} <- [done, cancelled] do
        assert {:error, %{code: :invalid_transition}} = detach(w, "marta", id, :work, work)
        assert [_] = stored(w, id).attachments
      end
    end

    test "WF74 a target without type or id is refused" do
      w = world()
      %{case_id: id} = start!(w)

      assert {:error, %{code: :invalid_input}} = detach(w, "marta", id, :case, id)
      assert {:error, %{code: :invalid_input}} = detach(w, "marta", id, :work, nil)
    end

    test "WF78 CaseDetached reaches no MCP event and no e-mail, and holds its frozen payload" do
      w = world()
      %{case_id: id} = start!(w)
      %{work: {work, _}} = things(w)
      follow = %{kind: :workflow, target: %{case: id}}
      {:ok, %{cursor: cursor}} = ListEvents.run(w.d, "marta", follow)
      attach!(w, "pedro", id, :work, work)
      detach!(w, "pedro", id, :work, work)

      assert {:ok, %{events: []}} =
               ListEvents.run(w.d, "marta", Map.put(follow, :cursor, cursor))

      assert Routing.category("CaseDetached") == nil
      assert FollowEvents.by_type("CaseDetached") == nil

      [%{data: data, stream: stream}] = events(w, "CaseDetached")
      assert stream == "case:#{id}"

      frozen =
        Path.join(__DIR__, "../../fixtures/events/knowledge.case_detached.json")
        |> File.read!()
        |> JSON.decode!()

      # `via` and `viaId` (the key that acted) are on the events of every module
      keys = data |> Map.drop([:via, :via_id, :human]) |> Map.keys()
      assert Enum.sort(Enum.map(keys, &Atom.to_string/1)) == frozen["data"]
    end

    test "WF76 what was detached hangs again, and the history keeps the three steps" do
      w = world()
      %{case_id: id} = start!(w)
      %{work: {work, _}} = things(w)

      attach!(w, "pedro", id, :work, work)
      detach!(w, "pedro", id, :work, work)
      assert %{attached: true} = attach!(w, "pedro", id, :work, work)

      assert shown(w, "pedro", id) == [{:work, work}]

      assert moves(w, "pedro", id) == [
               {:attached, :work, work},
               {:detached, :work, work},
               {:attached, :work, work}
             ]
    end

    test "WF56 WF76 moving the case to another version keeps what hangs and its history" do
      w = world()
      %{case_id: id} = start!(w)
      %{work: {work, _}, gap: {gap, _}} = things(w)
      attach!(w, "pedro", id, :work, work)
      attach!(w, "pedro", id, :gap, gap)
      detach!(w, "pedro", id, :work, work)
      before = moves(w, "pedro", id)
      next_version!(w, id)

      assert {:ok, %{status: :upgraded}} =
               Upgrade.run(w.d, "marta", %{request_id: req(), id: id})

      assert shown(w, "pedro", id) == [{:gap, gap}]
      assert moves(w, "pedro", id) == before
      assert %{attached: true} = attach!(w, "pedro", id, :work, work)
    end

    test "WF75 a case of an area the actor does not see is not found" do
      w = world()

      assert {:error, %{code: :not_found}} = detach(w, "pedro", "case_nope", :work, "work_1")
    end
  end

  defp types, do: [:claim, :document, :pointer, :work, :gap, :entity]
end
