defmodule Tejente.Networks.Memberships.Infrastructure.Persistence.EctoInvitationRepository do
  @moduledoc "Ecto adapter of `InvitationRepository`."
  @behaviour Tejente.Networks.Memberships.Domain.InvitationRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.InvitationSchema, as: Schema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @impl true
  def save(invitation) do
    case Repo.insert(struct(Schema, Schema.to_row(invitation))) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def update(invitation) do
    row = Schema.to_row(invitation)

    {count, _} =
      from(r in Schema, where: r.id == ^invitation.id)
      |> Repo.update_all(
        set: [
          token_hash: row.token_hash,
          expires_at: row.expires_at,
          status: row.status,
          accepted_by: row.accepted_by,
          updated_at: DateTime.utc_now()
        ]
      )

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  @impl true
  def search_by_hash(hash), do: Schema |> Repo.get_by(token_hash: hash) |> to_domain()

  @impl true
  def get(network_id, id),
    do: Schema |> Repo.get_by(id: id, network_id: network_id) |> to_domain()

  @impl true
  def list(network_id) do
    from(r in Schema,
      where: r.network_id == ^network_id,
      order_by: [desc: r.inserted_at, desc: r.id]
    )
    |> Repo.all()
    |> Enum.map(&Schema.to_domain/1)
  end

  @impl true
  def get_locked(hash) do
    from(r in Schema, where: r.token_hash == ^hash, lock: "FOR UPDATE")
    |> Repo.one()
    |> to_domain()
  end

  @impl true
  def delete_all(network_id) do
    Repo.delete_all(from(r in Schema, where: r.network_id == ^network_id))
    :ok
  end

  defp to_domain(nil), do: nil
  defp to_domain(row), do: Schema.to_domain(row)
end
