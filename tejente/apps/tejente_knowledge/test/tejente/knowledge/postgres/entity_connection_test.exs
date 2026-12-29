defmodule Tejente.Knowledge.Postgres.EntityConnectionTest do
  # EN6, EN34 (SPRINT-151, ADR-144) on PostgreSQL: the address and the trust an entity of the release before
  # stored stay in its row, unread, and both releases read the same rows.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Get, Merge, Update}
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  @address "https://crm.example.com/secret-path"
  # the fields of an entity in the release before: it decodes with `struct!`, which refuses any other
  @before ~w(aliases area author created_at document_id document_kind external_id history id kind member_id
             merged_at merged_into name person_kind responsible trusted type updated_at webhook_url)

  setup_all do: Postgres.real_connections()

  setup do
    d = Postgres.world().d

    for {name, kind} <- [{"sistema", :system}, {"cliente", :generic}] do
      {:ok, _} =
        DeclareType.run(d, "marta", %{request_id: req(), area: "projects", name: name, kind: kind})
    end

    %{d: d}
  end

  defp system!(d, name) do
    cmd = %{request_id: req(), area: "projects", type: "sistema", name: name}
    {:ok, %{entity_id: id}} = Create.run(d, "marta", cmd)
    id
  end

  defp connect!(d, id) do
    entity = %{d.entities.get(d.scope, id) | webhook_url: @address, trusted: true}
    d.uow.in_area(d.scope, "projects", fn tx -> :ok = d.entities.save(tx, entity) end)
  end

  # the stored fields of the row, as they are in the column
  defp row(id) do
    %{rows: [[data]]} = Repo.query!("SELECT data FROM knowledge.entities WHERE id = $1", [id])
    data["f"]
  end

  defp kept?(id), do: match?(%{"webhook_url" => @address, "trusted" => true}, row(id))

  defp update!(d, id, fields),
    do: {:ok, _} = Update.run(d, "marta", Map.merge(%{request_id: req(), id: id}, fields))

  test "EN6 an update, a type change and a merge leave the stored values in the rows, unread", %{
    d: d
  } do
    id = system!(d, "CRM")
    other = system!(d, "CRM viejo")
    Enum.each([id, other], &connect!(d, &1))

    update!(d, id, %{name: "CRM nuevo"})
    assert kept?(id)

    {:ok, _} =
      Merge.run(d, "marta", %{request_id: req(), from: other, into: id, reason: "el mismo"})

    assert kept?(id) and kept?(other)

    update!(d, id, %{type: "cliente"})
    assert kept?(id)

    {:ok, shown} = Get.run(d, "marta", %{id: id})
    refute inspect(shown, limit: :infinity, printable_limit: :infinity) =~ "secret-path"
    refute Map.has_key?(shown, :webhook_url) or Map.has_key?(shown, :trusted)
  end

  test "EN6 the release before reads an entity written by this one, and this one the old ones", %{
    d: d
  } do
    id = system!(d, "CRM")
    assert id |> row() |> Map.keys() |> Enum.sort() == @before

    connect!(d, id)
    assert %{webhook_url: @address, trusted: true} = d.entities.get(d.scope, id)
    assert {:ok, %{name: "CRM"}} = Get.run(d, "marta", %{id: id})
  end
end
