defmodule Tejente.Knowledge.Shared.Infrastructure.EctoIdempotencyStore do
  @moduledoc """
  Result of every write request by `requestId` (ADR-005/020). Inside a transaction a second save fails with
  `:duplicate_request`, which rolls back the effects of the duplicate request;
  outside one there are no effects to undo and the first result stays.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.IdempotencyStore

  alias Tejente.Knowledge.Shared.Domain.{DomainError, Tx}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @insert "INSERT INTO knowledge.idempotency (network_id, key, result) VALUES ($1, $2, $3)"

  @impl true
  def get(scope, key) do
    case Sql.rows(
           "SELECT result FROM knowledge.idempotency WHERE network_id = $1 AND key = $2",
           [Sql.network(scope), key]
         ) do
      [[result]] -> Codec.decode(result)
      [] -> nil
    end
  end

  @impl true
  def save(reader, key, result) do
    params = [Sql.network(reader), key, Codec.encode(result)]

    case reader do
      %Tx{} -> insert_once(key, params)
      _scope -> Sql.run(@insert <> " ON CONFLICT DO NOTHING", params)
    end

    :ok
  end

  defp insert_once(key, params) do
    Sql.run(@insert, params)
  rescue
    e in Postgrex.Error ->
      if e.postgres.code == :unique_violation,
        do: duplicate!(key),
        else: reraise(e, __STACKTRACE__)
  end

  defp duplicate!(key) do
    raise DomainError.new(
            :duplicate_request,
            "Another call with the same requestId already ran (#{key}). Retry to get its result."
          )
  end
end
