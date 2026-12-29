defmodule Tejente.Knowledge.Workflows.Infrastructure.EctoWorkflowStore do
  @moduledoc """
  Workflows and versions: the object in `data`, the area, state and workflow beside it to filter. Which
  external systems a version tells (`WorkflowVersion.detached_fields/0`) is only in its column (ADR-142).

  A phase done by an external system (ADR-143) is stored in `data` as done by a person with the id of the
  system, so that the release before loads and draws it and stalls a case that reaches it; which phases are of
  a system is only in the column `systems`, which that release leaves as it is when it saves a version again.
  """
  @behaviour Tejente.Knowledge.Workflows.Domain.WorkflowStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}
  alias Tejente.Knowledge.Workflows.Domain.WorkflowVersion

  @select_version "SELECT data, notifies, systems FROM knowledge.workflow_versions"

  @impl true
  def get(reader, id) do
    one(
      "SELECT data FROM knowledge.workflows WHERE network_id = $1 AND id = $2" <>
        Sql.for_update(reader),
      [Sql.network(reader), id]
    )
  end

  @impl true
  def list(reader, filter) do
    Sql.objects(
      """
      SELECT data FROM knowledge.workflows
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text[] IS NULL OR state = ANY($3))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), filter[:areas], states(filter[:states])]
    )
  end

  @impl true
  def save(tx, workflow) do
    Sql.run(
      """
      INSERT INTO knowledge.workflows (network_id, id, area, state, data)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, state = $4, data = $5
      """,
      [
        Sql.network(tx),
        workflow.id,
        workflow.area,
        Atom.to_string(workflow.state),
        Codec.encode(workflow)
      ]
    )

    :ok
  end

  @impl true
  def get_version(reader, id) do
    case load_versions(
           @select_version <> " WHERE network_id = $1 AND id = $2" <> Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [found] -> found
      [] -> nil
    end
  end

  @impl true
  def versions(reader, workflow_id) do
    load_versions(
      @select_version <>
        " WHERE network_id = $1 AND workflow_id = $2 ORDER BY number" <> Sql.for_update(reader),
      [Sql.network(reader), workflow_id]
    )
  end

  @impl true
  def list_versions(reader, filter) do
    load_versions(
      """
      SELECT data, notifies, systems FROM knowledge.workflow_versions
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text[] IS NULL OR state = ANY($3))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), filter[:areas], states(filter[:states])]
    )
  end

  @impl true
  def save_version(tx, version) do
    Sql.run(
      """
      INSERT INTO knowledge.workflow_versions
        (network_id, id, workflow_id, number, area, state, data, notifies, systems)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
      ON CONFLICT (network_id, id) DO UPDATE SET state = $6, data = $7, notifies = $8, systems = $9
      """,
      [
        Sql.network(tx),
        version.id,
        version.workflow_id,
        version.number,
        version.area,
        Atom.to_string(version.state),
        encode_version(version),
        (version.notifies != [] && Codec.encode(version.notifies)) || nil,
        encode_systems(version.phases)
      ]
    )

    :ok
  end

  # A field of a phase that is not set is not written, so that an earlier release still loads it (ADR-082).
  @when_set ~w(on_overdue blocked_handoff)

  defp encode_version(version) do
    version = %{version | phases: Enum.map(version.phases, &as_stored/1)}

    %{"f" => %{"phases" => phases} = fields} =
      encoded = Codec.encode_without(version, WorkflowVersion.detached_fields())

    phases =
      Enum.map(phases, fn %{"f" => phase} = stored ->
        %{stored | "f" => Map.reject(phase, fn {k, v} -> k in @when_set and is_nil(v) end)}
      end)

    %{encoded | "f" => %{fields | "phases" => phases}}
  end

  defp as_stored(%{responsible: %{system: id}} = phase),
    do: %{phase | responsible: %{person: id}}

  defp as_stored(phase), do: phase

  # phase name => system, or NULL when no phase is of a system
  defp encode_systems(phases) do
    systems = for %{name: name, responsible: %{system: id}} <- phases, into: %{}, do: {name, id}
    if systems != %{}, do: Codec.encode(systems)
  end

  defp load_versions(sql, params) do
    for [data, notifies, systems] <- Sql.rows(sql, params) do
      version = struct!(Codec.decode(data), notifies: Codec.decode(notifies) || [])
      %{version | phases: restored(version.phases, Codec.decode(systems))}
    end
  end

  defp restored(phases, nil), do: phases

  defp restored(phases, systems) do
    Enum.map(phases, &restore(&1, systems[&1.name]))
  end

  defp restore(phase, nil), do: phase
  defp restore(phase, system), do: %{phase | responsible: %{system: system}}

  defp one(sql, params) do
    case Sql.objects(sql, params) do
      [found] -> found
      [] -> nil
    end
  end

  defp states(nil), do: nil
  defp states(states), do: Enum.map(states, &Atom.to_string/1)
end
