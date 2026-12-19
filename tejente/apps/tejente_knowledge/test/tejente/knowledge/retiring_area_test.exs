defmodule Tejente.Knowledge.RetiringAreaTest do
  # AR5: while an area is being retired, nothing new may be written into it; reads and other areas are untouched.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Domain.NetworkConfig

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  defp retiring(area_id) do
    for a <- areas(), do: if(a.id == area_id, do: %{a | status: :retiring}, else: a)
  end

  test "AR5 propose, ingest and report_gap are refused in a retiring area" do
    w = Fixture.setup(areas: retiring("projects"))

    assert {:error, %{code: :area_retiring}} =
             Propose.run(w.d, "marta", cmd(area: "projects", text: @wool))

    assert {:error, %{code: :area_retiring}} =
             Ingest.run(w.d, "marta", %{
               request_id: req(),
               area: "projects",
               source: %{
                 location: "drive://a",
                 file: %{content: "x", name: "a.txt", media_type: "text/plain"}
               }
             })

    assert {:error, %{code: :area_retiring}} =
             ReportGap.run(w.d, "pedro", %{
               request_id: req(),
               question: "How thick?",
               suggested_area: "projects"
             })
  end

  test "AR5 other areas keep working, and reading a retiring area still works" do
    w = Fixture.setup()
    id = active_claim(w, area: "projects", text: @wool)

    assert {:ok, %{status: :published}} =
             Propose.run(w.d, "marta", cmd(area: "projects", text: "Another claim in projects."))

    assert {:ok, %{results: [%{id: ^id} | _]}} = Search.run(w.d, "pedro", %{question: @wool})

    r = Fixture.setup(areas: retiring("projects"))

    assert {:ok, %{status: :queued}} =
             Propose.run(r.d, "pedro", cmd(area: "building-solutions", text: @wool))

    assert {:ok, %{answered: false}} = Search.run(r.d, "pedro", %{question: @wool})
  end

  test "AR5 the config reads the status of an area and refuses an unknown one" do
    config = fn status ->
      %{
        "areas" => [%{"id" => "projects", "owner" => "role:partner", "status" => status}],
        "actors" => []
      }
    end

    assert {:ok, %{areas: [%{status: :retiring}]}} = NetworkConfig.parse(config.("retiring"))
    assert {:ok, %{areas: [%{status: :active}]}} = NetworkConfig.parse(config.("active"))
    assert {:error, [problem]} = NetworkConfig.parse(config.("gone"))
    assert problem =~ "status must be active or retiring"
  end
end
