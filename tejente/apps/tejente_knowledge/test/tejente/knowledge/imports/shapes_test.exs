defmodule Tejente.Knowledge.Imports.ShapesTest do
  # NI3, NI4 (SPRINT-181): what a field of a stored document may hold.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Forms.Domain.{Field, FormVersion}
  alias Tejente.Knowledge.Imports.Infrastructure.Shapes
  alias Tejente.Knowledge.Shared.Infrastructure.Codec
  alias Tejente.Knowledge.Workflows.Domain.{Phase, WorkflowVersion}

  test "NI3 a yes or no nobody answered is taken, and another value is not" do
    document = %Document{id: "d1", area: "a", title: "t", depositor: "m", restricted: nil}
    assert Shapes.fields(document) == :ok
    assert {:error, _} = Shapes.fields(%{document | restricted: "yes"})
  end

  test "NI3 a yes or no nobody answered is written as no, also inside a phase or a field" do
    phase = %Phase{name: "plan", responsible: %{person: "m"}, closes: "c", work_title: "t"}
    phase = %{phase | requires_approval: nil}
    version = %WorkflowVersion{struct(WorkflowVersion) | phases: [phase]}
    field = %Field{key: "k", label: "l", type: :short_text, required: nil}
    form = %FormVersion{struct(FormVersion) | fields: [field]}
    document = %Document{id: "d1", area: "a", title: "t", depositor: "m", restricted: nil}

    for {table, term, read} <- [
          {"knowledge.workflow_versions", version, &hd(&1.phases).requires_approval},
          {"knowledge.form_versions", form, &hd(&1.fields).required},
          {"knowledge.documents", document, & &1.restricted}
        ] do
      line = %{"data" => Codec.encode(term)}
      assert %{"data" => data} = Shapes.answered(table, line)
      assert read.(Codec.decode(data)) == false, table
    end
  end
end
