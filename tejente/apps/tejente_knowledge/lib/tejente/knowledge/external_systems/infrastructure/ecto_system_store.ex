defmodule Tejente.Knowledge.ExternalSystems.Infrastructure.EctoSystemStore do
  @moduledoc "External systems on Postgres (ADR-141): columns, the address and the secret sealed."
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.SystemStore

  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.ExternalSystems.Infrastructure.Sealed
  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @columns "id, name, disabled, confirmed_sealed, confirmed_areas, draft_sealed, draft_areas, draft_pin_at, " <>
             "last_test_result, last_test_status, last_test_at, tests, created_by, created_at, " <>
             "waits_confirmation"

  # what a test may leave, as text in the table
  @results ~w(ok status insecure refused_address unresolved certificate timeout unreachable failed
              unreadable)a
  @actions ~w(registered confirmed changed disabled enabled)a

  @impl true
  def insert(tx, %ExternalSystem{} = system) do
    Sql.run(
      """
      INSERT INTO knowledge.external_systems (network_id, #{@columns})
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16)
      """,
      [Sql.network(tx) | values(Sql.network(tx), system)]
    )

    :ok
  end

  # what could not be opened (another :event_secret_key) is left as it is: only new values replace it
  @impl true
  def update(tx, %ExternalSystem{} = system) do
    Sql.run(
      """
      UPDATE knowledge.external_systems SET
        name = $3, disabled = $4,
        confirmed_sealed = CASE WHEN $17 THEN confirmed_sealed ELSE $5 END, confirmed_areas = $6,
        draft_sealed = CASE WHEN $18 THEN draft_sealed ELSE $7 END,
        draft_areas = $8, draft_pin_at = $9, last_test_result = $10, last_test_status = $11,
        last_test_at = $12, tests = $13, created_by = $14, created_at = $15,
        waits_confirmation = $16
      WHERE network_id = $1 AND id = $2
      """,
      [Sql.network(tx) | values(Sql.network(tx), system)] ++
        [Endpoint.unreadable?(system.confirmed), Endpoint.unreadable?(system.draft)]
    )

    :ok
  end

  defp values(network, s) do
    test = s.last_test || %{result: nil, status: nil, at: nil}

    [
      s.id,
      s.name,
      s.disabled,
      sealed(network, s.id, "confirmed", s.confirmed),
      areas(s.confirmed),
      sealed(network, s.id, "draft", s.draft),
      areas(s.draft),
      s.draft && s.draft.pin_at,
      test.result && Atom.to_string(test.result),
      test.status,
      test.at,
      s.tests,
      s.created_by,
      s.created_at,
      s.waits_confirmation
    ]
  end

  defp context(network, id, slot), do: "#{network}|#{id}|#{slot}"

  defp sealed(_network, _id, _slot, nil), do: nil
  defp sealed(_network, _id, _slot, %Endpoint{url: nil, secret: nil}), do: nil

  defp sealed(network, id, slot, endpoint),
    do: Sealed.seal(context(network, id, slot), endpoint)

  defp areas(%Endpoint{areas: areas}) when is_list(areas), do: areas
  defp areas(_), do: nil

  @impl true
  def get(reader, id) do
    case select(reader, "id = $2" <> Sql.for_update(reader), [id]) do
      [system] -> system
      [] -> nil
    end
  end

  @impl true
  def list(reader), do: select(reader, "true ORDER BY seq", [])

  defp select(reader, where, params) do
    network = Sql.network(reader)

    "SELECT #{@columns} FROM knowledge.external_systems WHERE network_id = $1 AND #{where}"
    |> Sql.rows([network | params])
    |> Enum.map(&system(network, &1))
  end

  defp system(network, [
         id,
         name,
         disabled,
         confirmed,
         confirmed_areas,
         draft,
         draft_areas,
         pin_at,
         result,
         status,
         tested_at,
         tests,
         created_by,
         created_at,
         waits
       ]) do
    %ExternalSystem{
      id: id,
      name: name,
      disabled: disabled,
      confirmed: endpoint(context(network, id, "confirmed"), confirmed, confirmed_areas, nil),
      draft: endpoint(context(network, id, "draft"), draft, draft_areas, pin_at),
      last_test: result && %{result: atom(@results, result), status: status, at: tested_at},
      tests: tests,
      created_by: created_by,
      created_at: created_at,
      waits_confirmation: waits
    }
  end

  defp endpoint(_context, nil, _areas, _pin_at), do: nil

  defp endpoint(context, sealed, areas, pin_at) do
    %{url: url, secret: secret} = Sealed.open(context, sealed)
    %Endpoint{url: url, secret: secret, areas: areas || :all, pin_at: pin_at}
  end

  defp atom(known, text), do: Enum.find(known, &(Atom.to_string(&1) == text))

  @impl true
  def add_pin(tx, pin) do
    :ok = retire_pins(tx, pin.system_id, pin.inserted_at)

    Sql.run(
      """
      INSERT INTO knowledge.external_system_pins
        (network_id, id, system_id, requester, email, ip_hash, salt, pin_hash, expires_at, inserted_at)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
      """,
      [
        Sql.network(tx),
        pin.id,
        pin.system_id,
        pin.requester,
        pin.email,
        pin.ip_hash,
        pin.salt,
        pin.pin_hash,
        pin.expires_at,
        pin.inserted_at
      ]
    )

    :ok
  end

  @impl true
  def retire_pins(tx, system_id, now) do
    Sql.run(
      "UPDATE knowledge.external_system_pins SET used_at = $3 " <>
        "WHERE network_id = $1 AND system_id = $2 AND used_at IS NULL",
      [Sql.network(tx), system_id, now]
    )

    :ok
  end

  @impl true
  def purge_pins(tx, before) do
    Sql.run(
      "DELETE FROM knowledge.external_system_pins WHERE network_id = $1 AND inserted_at < $2",
      [Sql.network(tx), before]
    )

    :ok
  end

  @impl true
  def count_pins(reader, by, value, since) do
    column = Map.fetch!(%{system: "system_id", email: "email", ip: "ip_hash"}, by)

    [[n]] =
      Sql.rows(
        "SELECT count(*) FROM knowledge.external_system_pins " <>
          "WHERE network_id = $1 AND #{column} = $2 AND inserted_at >= $3",
        [Sql.network(reader), value, since]
      )

    n
  end

  @impl true
  def claim_attempt(tx, system_id, requester, now, max) do
    case Sql.rows(
           """
           UPDATE knowledge.external_system_pins SET attempts = attempts + 1
           WHERE network_id = $1 AND system_id = $2 AND requester = $3 AND used_at IS NULL
             AND expires_at > $4 AND attempts < $5
           RETURNING id, salt, pin_hash
           """,
           [Sql.network(tx), system_id, requester, now, max]
         ) do
      [[id, salt, hash]] -> {:ok, %{id: id, salt: salt, pin_hash: hash}}
      [] -> :error
    end
  end

  @impl true
  def live_pin?(reader, system_id, requester, now, max) do
    Sql.rows(
      "SELECT 1 FROM knowledge.external_system_pins WHERE network_id = $1 AND system_id = $2 " <>
        "AND requester = $3 AND used_at IS NULL AND expires_at > $4 AND attempts < $5 LIMIT 1",
      [Sql.network(reader), system_id, requester, now, max]
    ) != []
  end

  @impl true
  def use_pin(tx, id, now) do
    Sql.run(
      "UPDATE knowledge.external_system_pins SET used_at = $3 WHERE network_id = $1 AND id = $2",
      [Sql.network(tx), id, now]
    )

    :ok
  end

  @impl true
  def log(tx, entry) do
    Sql.run(
      """
      INSERT INTO knowledge.external_system_history (network_id, id, system_id, action, actor, at)
      VALUES ($1, $2, $3, $4, $5, $6)
      """,
      [
        Sql.network(tx),
        entry.id,
        entry.system_id,
        Atom.to_string(entry.action),
        entry.actor,
        entry.at
      ]
    )

    :ok
  end

  @impl true
  def history(reader, system_id) do
    """
    SELECT id, system_id, action, actor, at FROM knowledge.external_system_history
    WHERE network_id = $1 AND system_id = $2 ORDER BY seq DESC
    """
    |> Sql.rows([Sql.network(reader), system_id])
    |> Enum.map(fn [id, system, action, actor, at] ->
      %{id: id, system_id: system, action: atom(@actions, action), actor: actor, at: at}
    end)
  end
end
