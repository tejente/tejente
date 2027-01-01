defmodule Tejente.Knowledge.Imports.ShapesTest do
  # NI3, NI4 (SPRINT-181): what a field of a stored document may hold.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Imports.Infrastructure.Shapes

  test "NI3 a yes or no nobody answered is taken, and another value is not" do
    document = %Document{id: "d1", area: "a", title: "t", depositor: "m", restricted: nil}
    assert Shapes.fields(document) == :ok
    assert {:error, _} = Shapes.fields(%{document | restricted: "yes"})
  end
end
