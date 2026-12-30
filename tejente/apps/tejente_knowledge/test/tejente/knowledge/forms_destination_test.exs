defmodule Tejente.Knowledge.FormsDestinationTest do
  @moduledoc "FM35-FM37: where the submissions of a form go, part of its version, checked on publish."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormCasesWorld

  alias Tejente.Knowledge.Forms.Application.{Create, Get, Pause, Publish, Update}

  setup do
    w = world()
    {:ok, w: w, wf: workflow!(w, "hr", phases())}
  end

  defp publish(w, id), do: Publish.run(w.d, "boss", %{request_id: req(), id: id})

  defp create(w, destination, extra \\ %{}),
    do:
      Create.run(
        w.d,
        "boss",
        Map.merge(
          %{
            request_id: req(),
            area: "hr",
            name: "Holidays",
            fields: fields(),
            destination: destination
          },
          extra
        )
      )

  test "FM35 the destination belongs to the version and form get shows it", %{w: w, wf: wf} do
    dest = %{
      workflow_id: wf,
      prefix: "Holiday",
      highlights: ["name"],
      name_field: "when",
      completes_first_phase: false
    }

    {:ok, %{form_id: id}} = create(w, dest)
    {:ok, form} = Get.run(w.d, "boss", %{id: id})
    assert form.destination.prefix == "Holiday"
    assert form.destination.highlights == ["name"]
    assert [%{destination: %{workflow_id: ^wf}}] = form.versions

    {:ok, _} = publish(w, id)
    cmd = %{request_id: req(), id: id, destination: %{}}
    {:ok, _} = Update.run(w.d, "boss", cmd)
    {:ok, form} = Get.run(w.d, "boss", %{id: id})
    # the draft has none, the published version keeps it until publish
    assert [%{destination: %{}}, newest] = form.versions
    refute Map.has_key?(newest, :destination)
  end

  test "FM35 refuses a destination that does not fit the fields", %{w: w, wf: wf} do
    for {dest, word} <- [
          {%{workflow_id: wf, highlights: ["nope"]}, "highlights"},
          {%{workflow_id: wf, highlights: List.duplicate("name", 11)}, "highlights"},
          {%{workflow_id: wf, name_field: "name"}, "nameField"},
          {%{workflow_id: wf, name_field: "mail"}, "nameField"},
          {%{workflow_id: wf, name_field: "phone"}, "nameField"},
          {%{workflow_id: wf, name_field: "nope"}, "nameField"},
          {%{workflow_id: wf, prefix: String.duplicate("a", 101)}, "prefix"},
          {%{prefix: "x"}, "workflowId"}
        ] do
      assert {:error, %{code: :invalid_input, message: message}} = create(w, dest)
      assert message =~ word
    end
  end

  test "FM36 publish refuses a workflow of another area", %{w: w} do
    other = workflow!(w, "open", phases())
    {:ok, %{form_id: id}} = create(w, %{workflow_id: other})
    assert {:error, %{code: :invalid_destination, message: message}} = publish(w, id)
    assert message =~ "of area hr"

    {:ok, %{form_id: id}} = create(w, %{workflow_id: "wf_none"})
    assert {:error, %{code: :invalid_destination}} = publish(w, id)
  end

  test "FM36 publish refuses to complete a phase with approval, a question or a system", %{w: w} do
    for {first, area} <- [
          {%{requires_approval: true}, "open"},
          {%{branches: [%{answer: "yes", to: "Do"}, %{answer: "no"}], next: nil}, "doors"},
          {%{responsible: %{system: system!(w, "shut")}}, "shut"}
        ] do
      wf = workflow!(w, area, phases(first))

      {:ok, %{form_id: id}} =
        create(w, %{workflow_id: wf, completes_first_phase: true}, %{area: area})

      assert {:error, %{code: :invalid_destination, message: message}} = publish(w, id)
      assert message =~ "Ask"
    end
  end

  test "FM36 a prefix with the forbidden data of the area is refused", %{w: w, wf: wf} do
    {:ok, %{form_id: id}} = create(w, %{workflow_id: wf, prefix: "12345678Z"})
    assert {:error, %{code: :forbidden_data}} = publish(w, id)
  end

  test "FM36 resuming a paused form checks nothing again", %{w: w, wf: wf} do
    {:ok, %{form_id: id}} = create(w, %{workflow_id: wf})
    {:ok, _} = publish(w, id)
    {:ok, _} = Pause.run(w.d, "boss", %{request_id: req(), id: id})
    archive!(w, wf)
    assert {:ok, %{state: :published}} = publish(w, id)
  end

  test "FM37 a copy into another area has no destination, one in the same area keeps it", %{
    w: w,
    wf: wf
  } do
    {:ok, %{form_id: id}} = create(w, %{workflow_id: wf})

    copy = fn area ->
      {:ok, %{form_id: copy}} =
        Create.run(w.d, "boss", %{request_id: req(), area: area, copy_of: id, name: "Copy"})

      {:ok, form} = Get.run(w.d, "boss", %{id: copy})
      form
    end

    refute Map.has_key?(copy.("open"), :destination)
    assert copy.("hr").destination.workflow_id == wf
  end

  test "FM38 publish and update warn when the workflow tells a system", %{w: w} do
    system = system!(w, "open")

    wf =
      workflow!(w, "open", phases(), [
        %{system: system, events: [%{event: "case.started"}]}
      ])

    {:ok, %{form_id: id}} = create(w, %{workflow_id: wf}, %{area: "open"})
    assert {:ok, %{warning: warning}} = publish(w, id)
    assert warning =~ "cannot be deleted"

    cmd = %{request_id: req(), id: id, name: "Other"}
    assert {:ok, %{warning: _}} = Update.run(w.d, "boss", cmd)

    quiet = workflow!(w, "doors", phases())
    {:ok, %{form_id: id}} = create(w, %{workflow_id: quiet}, %{area: "doors"})
    {:ok, result} = publish(w, id)
    refute Map.has_key?(result, :warning)
  end
end
