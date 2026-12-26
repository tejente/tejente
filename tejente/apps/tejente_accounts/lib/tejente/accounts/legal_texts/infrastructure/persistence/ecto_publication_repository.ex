defmodule Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoPublicationRepository do
  @moduledoc "Postgres adapter of `PublicationRepository` (table `accounts.legal_publications`)."
  @behaviour Tejente.Accounts.LegalTexts.Domain.PublicationRepository

  alias Tejente.Accounts.LegalTexts.Domain.Publication
  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @columns ~w(number operator_name operator_contact terms_en terms_es privacy_en privacy_es published_by published_at)a
  @list Enum.map_join(@columns, ", ", &Atom.to_string/1)

  @impl true
  def latest, do: one("ORDER BY number DESC LIMIT 1", [])

  @impl true
  def find(number) when is_integer(number) and number > 0 and number < 2_147_483_647,
    do: one("WHERE number = $1", [number])

  def find(_number), do: nil

  @impl true
  def history do
    %{rows: rows} =
      Repo.query!(
        "SELECT number, published_by, published_at FROM accounts.legal_publications ORDER BY number DESC"
      )

    for [number, by, at] <- rows,
        do: %{number: number, published_by: Ecto.UUID.load!(by), published_at: utc(at)}
  end

  @impl true
  def insert(%Publication{} = publication) do
    values =
      Enum.map(@columns, fn
        :published_by -> Ecto.UUID.dump!(publication.published_by)
        column -> Map.fetch!(publication, column)
      end)

    case Repo.query!(
           "INSERT INTO accounts.legal_publications (#{@list}) " <>
             "VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9) ON CONFLICT (number) DO NOTHING",
           values
         ) do
      %{num_rows: 1} -> :ok
      %{num_rows: 0} -> {:error, :taken}
    end
  end

  # a raw query answers a naive time: the column holds UTC
  defp utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")

  defp one(clause, params) do
    case Repo.query!("SELECT #{@list} FROM accounts.legal_publications #{clause}", params) do
      %{rows: [row]} ->
        fields = @columns |> Enum.zip(row) |> Map.new()

        struct!(Publication, %{
          fields
          | published_by: Ecto.UUID.load!(fields.published_by),
            published_at: utc(fields.published_at)
        })

      %{rows: []} ->
        nil
    end
  end
end
