defmodule Tejente.Knowledge.AccessRequests.Infrastructure.EctoAccessStore do
  @moduledoc "Access requests and grants: the object in `data`, the area, who and the state beside it to filter."
  @behaviour Tejente.Knowledge.AccessRequests.Domain.AccessStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get_request(reader, id), do: get(reader, "access_requests", id)

  @impl true
  def list_requests(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.access_requests
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text IS NULL OR requester = $3)
        AND ($4::text[] IS NULL OR state = ANY($4))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:areas], f[:requester], states(f[:states])]
    )
  end

  @impl true
  def save_request(tx, request) do
    Sql.run(
      """
      INSERT INTO knowledge.access_requests (network_id, id, area, requester, state, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, state = $5, data = $6
      """,
      [
        Sql.network(tx),
        request.id,
        request.area,
        request.requester,
        Atom.to_string(request.state),
        Codec.encode(request)
      ]
    )

    :ok
  end

  @impl true
  def get_grant(reader, id), do: get(reader, "access_grants", id)

  @impl true
  def list_grants(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.access_grants
      WHERE network_id = $1
        AND ($2::text IS NULL OR beneficiary = $2)
        AND ($3::text[] IS NULL OR state = ANY($3))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:beneficiary], states(f[:states])]
    )
  end

  @impl true
  def save_grant(tx, grant) do
    Sql.run(
      """
      INSERT INTO knowledge.access_grants (network_id, id, beneficiary, state, data)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, id) DO UPDATE SET state = $4, data = $5
      """,
      [
        Sql.network(tx),
        grant.id,
        grant.beneficiary,
        Atom.to_string(grant.state),
        Codec.encode(grant)
      ]
    )

    :ok
  end

  # `table` is a constant of this module, never user input.
  defp get(reader, table, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.#{table} WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [object] -> object
      [] -> nil
    end
  end

  defp states(nil), do: nil
  defp states(states), do: Enum.map(states, &Atom.to_string/1)
end
