defmodule Tejente.Knowledge.ListImportsTest do
  # WB10: the documents a member sent and where each import stands.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Ingest.Application.{Ingest, ListImports}

  defp send_doc(w, actor, area, name) do
    {:ok, %{status: :queued, job_id: id}} =
      Ingest.run(w.d, actor, %{
        request_id: req(),
        area: area,
        source: %{
          location: "drive://" <> name,
          file: %{content: "Some text.", name: name <> ".txt", media_type: "text/plain"}
        }
      })

    id
  end

  test "WB10 lists the caller's own imports, newest first, with their state" do
    w = setup()
    first = send_doc(w, "ana", "building-solutions", "a")
    second = send_doc(w, "ana", "building-solutions", "b")
    _other = send_doc(w, "marta", "projects", "c")

    assert {:ok, %{imports: [%{id: ^second, status: :pending}, %{id: ^first}]}} =
             ListImports.run(w.d, "ana")

    assert {:ok, %{imports: [_]}} = ListImports.run(w.d, "marta")
    assert {:ok, %{imports: []}} = ListImports.run(w.d, "pedro")
  end

  test "WB10 limit is checked and cuts the list" do
    w = setup()
    for n <- 1..3, do: send_doc(w, "ana", "building-solutions", "d#{n}")

    assert {:ok, %{imports: [_]}} = ListImports.run(w.d, "ana", %{limit: 1})
    assert {:error, %{code: :invalid_input}} = ListImports.run(w.d, "ana", %{limit: 0})
  end
end
