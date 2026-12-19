defmodule Tejente.Knowledge.WorkHandoffTest do
  @moduledoc "WK6–WK8 (request 17): assigning sends the handoff, a handoff can be about a work, and taking it starts it."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Inbox, Send}
  alias Tejente.Knowledge.Work.Application.{Create, Get, Update}

  @muse %{key: "muse", key_id: "k-muse"}
  @claude %{key: "claude-code", key_id: "k-claude"}

  defp world(opts \\ []), do: Tejente.Knowledge.Test.Fixture.setup(opts)

  defp create(w, actor, fields \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "projects", title: "Probar OAuth con Muse real"},
        Map.new(fields)
      )

    Create.run(w.d, actor, cmd, @muse)
  end

  defp update(w, actor, id, fields),
    do: Update.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, Map.new(fields)), @muse)

  defp inbox(w, actor, opts \\ @claude) do
    {:ok, %{handoffs: handoffs}} = Inbox.run(w.d, actor, %{}, opts)
    handoffs
  end

  defp work(w, actor, id) do
    {:ok, work} = Get.run(w.d, actor, %{id: id})
    work
  end

  defp hidden_world do
    areas =
      Enum.map(areas(), fn
        %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
        a -> a
      end)

    world(areas: areas)
  end

  describe "assigning sends the handoff (WK6)" do
    test "WK6 each new assignee gets one handoff anchored to the work, from who assigned" do
      w = world()

      {:ok, %{work_id: id, handoffs: handoffs}} =
        create(w, "pedro", %{
          acceptance: "Muse se conecta con el correo y el PIN.",
          assignees: ["ana", "luis"]
        })

      assert Enum.sort_by(handoffs, & &1.to) == [
               %{to: "ana", status: :sent},
               %{to: "luis", status: :sent}
             ]

      for who <- ["ana", "luis"] do
        assert [
                 %{
                   from: "pedro",
                   anchor: %{type: :work, id: ^id},
                   anchor_visible: true,
                   pending: true
                 } = h
               ] =
                 inbox(w, who)

        [message] = h.messages
        assert message.text =~ "Te han asignado un trabajo: Probar OAuth con Muse real"
        assert message.text =~ "Criterio de aceptación: Muse se conecta"
      end

      # the sender has it too, not pending
      assert [%{pending: false}, %{pending: false}] = inbox(w, "pedro", @muse)
    end

    test "WK6 whoever assigns themselves is not told, and nobody is told twice" do
      w = world()
      {:ok, %{handoffs: handoffs}} = create(w, "pedro", %{assignees: ["pedro", "ana"]})

      assert Enum.sort_by(handoffs, & &1.to) == [
               %{to: "ana", status: :sent},
               %{to: "pedro", status: :self}
             ]

      assert inbox(w, "pedro", @muse) |> length() == 1
    end

    test "WK6 assigning later tells only who is new; reassigning tells the new one and keeps who had it" do
      w = world()
      {:ok, %{work_id: id}} = create(w, "pedro", %{assignees: ["ana"]})

      {:ok, %{handoffs: handoffs}} = update(w, "pedro", id, %{assign: ["ana", "luis"]})
      assert handoffs == [%{to: "luis", status: :sent}]
      assert length(inbox(w, "ana")) == 1
      assert length(inbox(w, "luis")) == 1

      {:ok, %{handoffs: reassigned}} =
        update(w, "marta", id, %{assign: ["rosa"], unassign: ["ana"]})

      assert reassigned == [%{to: "rosa", status: :sent}]
      assert %{assignees: ["luis", "rosa"]} = work(w, "pedro", id)

      assert %{detail: %{from: ["ana"]}} =
               Enum.find(work(w, "pedro", id).history, &(&1.kind == :unassigned))
    end

    test "WK6 repeating the request sends nothing twice" do
      w = world()
      cmd = %{request_id: req(), area: "projects", title: "Una sola vez", assignees: ["ana"]}
      {:ok, first} = Create.run(w.d, "pedro", cmd, @muse)
      {:ok, again} = Create.run(w.d, "pedro", cmd, @muse)

      assert first == again
      assert length(inbox(w, "ana")) == 1
    end

    test "WK6 a handoff that cannot be sent does not undo the assignment, and the answer says which" do
      w = hidden_world()

      # pedro (employee) does not see the area: he is assigned, but cannot be handed anything about it
      {:ok, %{work_id: id, handoffs: handoffs}} =
        create(w, "marta", %{assignees: ["pedro", "luis"]})

      assert Enum.sort_by(handoffs, & &1.to) == [
               %{to: "luis", status: {:failed, :anchor_not_found}},
               %{to: "pedro", status: {:failed, :anchor_not_found}}
             ]

      assert %{assignees: ["pedro", "luis"]} = work(w, "marta", id)
      assert inbox(w, "pedro") == []
    end
  end

  describe "a handoff about a work (WK7)" do
    test "WK7 workId is an anchor like claim, document, gap and area, and needs the work to be seen by both sides" do
      w = world()
      {:ok, %{work_id: id}} = create(w, "pedro")

      assert {:ok, %{handoff_id: _}} =
               Send.run(
                 w.d,
                 "pedro",
                 %{request_id: req(), to: "ana", text: "Te paso este trabajo", work_id: id},
                 @muse
               )

      assert {:error, %{code: :anchor_not_found}} =
               Send.run(
                 w.d,
                 "pedro",
                 %{request_id: req(), to: "ana", text: "x", work_id: "work_missing"},
                 @muse
               )

      # two anchors are one too many
      assert {:error, %{code: :anchor_required}} =
               Send.run(
                 w.d,
                 "pedro",
                 %{request_id: req(), to: "ana", text: "x", work_id: id, area: "projects"},
                 @muse
               )
    end

    test "WK7 a work nobody on one side sees answers like a missing one" do
      w = hidden_world()
      {:ok, %{work_id: id}} = create(w, "marta")

      missing =
        Send.run(
          w.d,
          "marta",
          %{request_id: req(), to: "pedro", text: "x", work_id: "work_missing"},
          @muse
        )

      hidden =
        Send.run(w.d, "marta", %{request_id: req(), to: "pedro", text: "x", work_id: id}, @muse)

      assert {:error, %{code: :anchor_not_found}} = missing
      assert {:error, %{code: :anchor_not_found, message: message}} = hidden
      assert message =~ "work"
      refute message =~ "projects"
    end

    test "WK7 the inbox says whether the reader still sees the work the handoff is about" do
      w = world()
      {:ok, %{work_id: id}} = create(w, "pedro", %{assignees: ["ana"]})
      assert [%{anchor: %{type: :work, id: ^id}, anchor_visible: true}] = inbox(w, "ana")
    end
  end

  describe "taking it starts it (WK8)" do
    defp handoff_of(w, actor) do
      [%{handoff_id: id}] = inbox(w, actor)
      id
    end

    test "WK8 the assignee who acknowledges moves an open work to in_progress, and the history says why" do
      w = world()
      {:ok, %{work_id: id}} = create(w, "pedro", %{assignees: ["ana"]})
      assert %{state: :open} = work(w, "ana", id)

      {:ok, _} =
        Acknowledge.run(
          w.d,
          "ana",
          %{request_id: req(), handoff_id: handoff_of(w, "ana")},
          @claude
        )

      assert %{state: :in_progress, history: history} = work(w, "ana", id)

      assert %{kind: :state, by: "ana", detail: %{from: :open, to: :in_progress}, reason: reason} =
               List.last(history)

      assert reason =~ "Acuse de recibo"
    end

    test "WK8 it changes nothing else: not a work already blocked, not a closed one, not a person who is not an assignee" do
      w = world()
      {:ok, %{work_id: id}} = create(w, "pedro", %{assignees: ["ana", "luis"]})
      {:ok, _} = update(w, "pedro", id, %{state: :in_progress})
      {:ok, _} = update(w, "pedro", id, %{state: :blocked, reason: "Espera el visto bueno"})

      {:ok, _} =
        Acknowledge.run(
          w.d,
          "ana",
          %{request_id: req(), handoff_id: handoff_of(w, "ana")},
          @claude
        )

      assert %{state: :blocked} = work(w, "pedro", id)

      # the one who handed it over acknowledges a reply: he is not an assignee, so nothing moves
      {:ok, %{work_id: other}} = create(w, "pedro", %{assignees: ["ana"]})
      [%{handoff_id: hid}] = Enum.filter(inbox(w, "ana"), &(&1.anchor.id == other))
      {:ok, _} = sender_acknowledges(w, hid)
      assert %{state: :open} = work(w, "pedro", other)
    end

    test "WK8 a handoff about anything else never touches a work" do
      w = world()
      {:ok, %{work_id: id}} = create(w, "pedro", %{assignees: ["ana"]})

      {:ok, %{handoff_id: hid}} =
        Send.run(
          w.d,
          "pedro",
          %{request_id: req(), to: "ana", text: "Mira el área", area: "projects"},
          @muse
        )

      {:ok, _} = Acknowledge.run(w.d, "ana", %{request_id: req(), handoff_id: hid}, @claude)
      assert %{state: :open} = work(w, "pedro", id)
    end
  end

  # The sender replies to a handoff it sent: it can read it and acknowledge it, and it is no assignee.
  defp sender_acknowledges(w, hid),
    do: Acknowledge.run(w.d, "pedro", %{request_id: req(), handoff_id: hid}, @muse)
end
