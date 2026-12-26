defmodule Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoAcceptanceRepository do
  @moduledoc "Postgres adapter of `AcceptanceRepository` (table `accounts.legal_acceptances`)."
  @behaviour Tejente.Accounts.LegalTexts.Domain.AcceptanceRepository

  alias Tejente.Accounts.LegalTexts.Domain.Acceptance
  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @columns "user_id, number, hash, locale, accepted_at"

  @impl true
  def add(%Acceptance{} = acceptance) do
    # no target: it covers both unique indexes, the one by number and the one of the default texts
    Repo.query!(
      "INSERT INTO accounts.legal_acceptances (#{@columns}) VALUES ($1, $2, $3, $4, $5) " <>
        "ON CONFLICT DO NOTHING",
      [
        Ecto.UUID.dump!(acceptance.user_id),
        acceptance.number,
        acceptance.hash,
        acceptance.locale,
        acceptance.accepted_at
      ]
    )

    :ok
  end

  @impl true
  def find(user_id, number),
    do: one("AND number = $2", [Ecto.UUID.dump!(user_id), number])

  @impl true
  def latest(user_id),
    do: one("ORDER BY accepted_at DESC, id DESC LIMIT 1", [Ecto.UUID.dump!(user_id)])

  @impl true
  def pending(user_id, platform_roles) do
    query = """
    SELECT p.number
    FROM (SELECT max(number) AS number FROM accounts.legal_publications) p
    JOIN accounts.users u ON u.id = $1 AND NOT u.roles && $2::text[]
    WHERE p.number IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM accounts.legal_acceptances a WHERE a.user_id = u.id AND a.number = p.number
      )
    """

    case Repo.query!(query, [Ecto.UUID.dump!(user_id), platform_roles]) do
      %{rows: [[number]]} -> number
      %{rows: []} -> nil
    end
  end

  @impl true
  def totals(number, platform_roles) do
    query = """
    SELECT count(a.user_id), count(*) - count(a.user_id)
    FROM accounts.users u
    LEFT JOIN accounts.legal_acceptances a ON a.user_id = u.id AND a.number = $1
    WHERE NOT u.roles && $2::text[]
    """

    %{rows: [[accepted, pending]]} = Repo.query!(query, [number, platform_roles])
    %{accepted: accepted, pending: pending}
  end

  defp one(clause, params) do
    query = "SELECT #{@columns} FROM accounts.legal_acceptances WHERE user_id = $1 #{clause}"

    case Repo.query!(query, params) do
      %{rows: [[user_id, number, hash, locale, at]]} ->
        %Acceptance{
          user_id: Ecto.UUID.load!(user_id),
          number: number,
          hash: hash,
          locale: locale,
          # a raw query answers a naive time: the column holds UTC
          accepted_at: DateTime.from_naive!(at, "Etc/UTC")
        }

      %{rows: []} ->
        nil
    end
  end
end
