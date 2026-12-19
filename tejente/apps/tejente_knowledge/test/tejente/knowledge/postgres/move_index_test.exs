defmodule Tejente.Knowledge.Postgres.MoveIndexTest do
  @moduledoc "MV4 (request 11): the rows of a claim and of its phrasings follow it to its new area."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  @dimensions Application.compile_env!(:tejente_knowledge, :embedding_dimensions)
  @uow Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork
  @vectors Tejente.Knowledge.Search.Infrastructure.EctoVectorIndex
  @lexical Tejente.Knowledge.Search.Infrastructure.EctoLexicalIndex

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    %{scope: Scope.new("acme")}
  end

  defp vector, do: Enum.map(0..(@dimensions - 1), &if(&1 == 0, do: 1.0, else: 0.0))

  test "MV4 vector and lexical rows, phrasings included, take the new area and version", %{
    scope: scope
  } do
    meta = %{area: "building", kind: :claim, model: "m", claim_id: "claim_1", version: 1}

    @uow.in_area(scope, "building", fn tx ->
      @vectors.upsert(tx, "claim_1", vector(), Map.put(meta, :origin, :text))
      @vectors.upsert(tx, "claim_1#q1", vector(), Map.put(meta, :origin, :alias))
      @lexical.upsert(tx, "claim_1", "roof membrane", Map.put(meta, :origin, :text))
      @lexical.upsert(tx, "claim_1#q1", "which membrane", Map.put(meta, :origin, :alias))
      @vectors.upsert(tx, "claim_2", vector(), %{meta | claim_id: "claim_2", version: 1})
    end)

    @uow.in_areas(scope, ["building", "projects"], fn tx ->
      :ok = @vectors.set_area(tx, "claim_1", "projects", 2)
      :ok = @lexical.set_area(tx, "claim_1", "projects", 2)
    end)

    filter = %{kinds: [:claim], origins: [:text, :alias]}

    assert [%{id: "claim_1"}] =
             @vectors.nearest(scope, vector(), 5, Map.put(filter, :areas, ["projects"]))

    assert [%{id: "claim_2"}] =
             @vectors.nearest(scope, vector(), 5, Map.put(filter, :areas, ["building"]))

    assert [%{id: "claim_1"}] =
             @lexical.search(scope, "membrane", 5, Map.put(filter, :areas, ["projects"]))

    assert @lexical.search(scope, "membrane", 5, Map.put(filter, :areas, ["building"])) == []

    # the phrasings stay current for the new version: the sweep does not generate them again
    assert @lexical.alias_version(scope, "claim_1") == 2
  end
end
