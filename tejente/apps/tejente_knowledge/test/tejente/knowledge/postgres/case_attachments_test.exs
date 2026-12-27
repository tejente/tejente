defmodule Tejente.Knowledge.Postgres.CaseAttachmentsTest do
  @moduledoc """
  WF72 (ADR-132), in PostgreSQL: reading a case with 100 things of one type takes the queries of a case with
  one, and a case stored before works, gaps and entities could hang still loads.
  """
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Cases.Application.Get
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Repo}
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres
  @at ~U[2026-12-19 10:00:00Z]
  @types [:claim, :document, :pointer, :work, :gap, :entity]

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    :ok
  end

  defp write(w, fun), do: EctoUnitOfWork.in_areas(w.d.scope, ["projects"], fun)

  # `n` things of `type` seen by everybody, saved
  defp things(w, :claim, n),
    do: save(w, :claims, n, &Helpers.claim(&1, area: "projects"))

  defp things(w, :work, n), do: save(w, :work, n, &Helpers.work(&1, area: "projects"))
  defp things(w, :gap, n), do: save(w, :gaps, n, &Helpers.gap(&1, area: "projects"))

  defp things(w, :entity, n),
    do: save(w, :entities, n, &Helpers.entity(&1, area: "projects"))

  # each pointer at an entity of its own: the destinations are read with one query too
  defp things(w, :pointer, n) do
    destinations = save(w, :entities, n, &Helpers.entity("dest-#{&1}", area: "projects"))

    destinations =
      destinations
      |> Enum.with_index(1)
      |> Map.new(fn {id, i} -> {"pointer-#{i}", id} end)

    save(
      w,
      :pointers,
      n,
      fn id ->
        Helpers.pointer(id, area: "projects", destination: destinations[id], state: :active)
      end,
      "pointer"
    )
  end

  defp things(w, :document, n),
    do: save(w, :documents, n, &document/1)

  defp save(w, store, n, build, prefix \\ nil) do
    built = for i <- 1..n, do: build.("#{prefix || store}-#{i}")

    write(w, fn tx ->
      Enum.each(built, &(:ok = Map.fetch!(w.d, store).save(tx, &1)))
    end)

    Enum.map(built, & &1.id)
  end

  defp document(id) do
    %Tejente.Knowledge.Documents.Domain.Document{
      id: id,
      area: "projects",
      title: "Document #{id}",
      depositor: "marta",
      status: :active,
      versions: []
    }
  end

  defp case!(w, id, attachments) do
    c =
      Case.start(%{
        id: id,
        area: "projects",
        workflow_id: "workflow_1",
        version_id: "wfv_1",
        version: 1,
        name: "Acme",
        author: "marta",
        at: @at
      })

    c =
      Enum.reduce(attachments, c, fn {type, thing}, c ->
        {:ok, c, true} = Case.attach(c, type, thing, "marta", @at)
        c
      end)

    write(w, &(:ok = w.d.cases.save(&1, c)))
  end

  # the queries one read makes, and what it answers
  defp queries(w, case_id) do
    test = self()
    handler = "queries-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _, _, %{query: query}, _ -> send(test, {handler, query}) end,
      nil
    )

    {:ok, view} =
      Get.run(w.d, "marta", %{id: case_id, with_titles: @types, with_history_titles: true})

    :telemetry.detach(handler)
    {view, drain(handler, [])}
  end

  defp drain(handler, acc) do
    receive do
      {^handler, query} -> drain(handler, [query | acc])
    after
      0 -> acc
    end
  end

  for type <- @types do
    test "WF72 100 attachments of type #{type} take the queries of one" do
      w = Postgres.world()
      type = unquote(type)
      ids = things(w, type, 100)
      case!(w, "case_one", [{type, hd(ids)}])
      case!(w, "case_full", Enum.map(ids, &{type, &1}))

      {one, of_one} = queries(w, "case_one")
      {full, of_full} = queries(w, "case_full")

      assert [_] = one.attachments
      assert length(full.attachments) == 100
      assert Enum.all?(full.attachments, &Map.has_key?(&1, :title))
      assert of_one != []
      assert length(of_full) == length(of_one)
    end
  end

  test "WF72 a case stored before works, gaps and entities could hang loads and reads" do
    w = Postgres.world()
    [claim] = things(w, :claim, 1)

    stored =
      Path.join(__DIR__, "../../../fixtures/cases/before_attachments.json")
      |> File.read!()
      |> String.replace("CLAIM_ID", claim)

    Repo.query!(
      "INSERT INTO knowledge.cases (network_id, id, area, workflow_id, state, data) " <>
        "VALUES ($1, 'case_old', 'projects', 'workflow_1', 'open', $2::jsonb)",
      [w.d.scope.network_id, Jason.decode!(stored)]
    )

    assert %Case{state: :open, attachments: [%{type: :claim, by: "marta"}]} =
             w.d.cases.get(w.d.scope, "case_old")

    assert {:ok, view} = Get.run(w.d, "pedro", %{id: "case_old", with_titles: @types})
    assert [%{type: :claim, id: ^claim, title: "Text of " <> _}] = view.attachments
    assert [:started, :phase, :attached] = Enum.map(view.history, & &1.kind)
  end
end
