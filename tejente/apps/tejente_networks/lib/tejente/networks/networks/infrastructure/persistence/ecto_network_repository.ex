defmodule Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository do
  @moduledoc "Ecto adapter of `NetworkRepository`."
  @behaviour Tejente.Networks.Networks.Domain.NetworkRepository

  alias Tejente.Networks.Networks.Infrastructure.Persistence.NetworkSchema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  import Ecto.Query, only: [from: 2]

  @impl true
  def save(network) do
    # a row that reserves the id of an import is not overwritten
    changeset = NetworkSchema.changeset(network)
    now = DateTime.utc_now()

    replace =
      from(n in NetworkSchema,
        where: is_nil(n.importing_job),
        update: [
          set: [
            name: ^network.name,
            status: ^Atom.to_string(network.status),
            updated_at: ^now
          ]
        ]
      )

    changeset
    |> Repo.insert(on_conflict: replace, conflict_target: :id, stale_error_field: :id)
    |> case do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def end_onboarding(id, at) do
    from(n in NetworkSchema, where: n.id == ^id.value and is_nil(n.onboarding_ended_at))
    |> Repo.update_all(set: [onboarding_ended_at: at, updated_at: at])

    :ok
  end

  @impl true
  def require_ai_key(id, required) do
    from(n in NetworkSchema, where: n.id == ^id.value)
    |> Repo.update_all(set: [own_ai_key_required: required, updated_at: DateTime.utc_now()])

    :ok
  end

  @impl true
  def search(id), do: id.value |> existing() |> Repo.one() |> to_domain()

  @impl true
  def taken?(id), do: Repo.exists?(from(n in NetworkSchema, where: n.id == ^id.value))

  @impl true
  def reserve(id, name, job) do
    now = DateTime.utc_now()

    row = %{
      id: id.value,
      name: name,
      # the release before this one takes it for a tombstone and shows nothing of it
      status: "deleted",
      importing_job: job,
      own_ai_key_required: false,
      origin: "instance",
      inserted_at: now,
      updated_at: now
    }

    case Repo.insert_all(NetworkSchema, [row], on_conflict: :nothing, conflict_target: :id) do
      {1, _} -> :ok
      {0, _} -> :taken
    end
  end

  @impl true
  def release(id, job) do
    Repo.delete_all(
      from(n in NetworkSchema, where: n.id == ^id.value and n.importing_job == ^job)
    )

    :ok
  end

  @impl true
  def materialize(id, job, fields) do
    set =
      [importing_job: nil, status: "active", updated_at: DateTime.utc_now()] ++
        Keyword.new(Map.take(fields, [:name, :inserted_at, :onboarding_ended_at]))

    from(n in NetworkSchema, where: n.id == ^id.value and n.importing_job == ^job)
    |> Repo.update_all(set: set)
    |> case do
      {1, _} -> :ok
      {0, _} -> :lost
    end
  end

  @impl true
  def created_at(id) do
    from(n in existing(id.value), select: n.inserted_at) |> Repo.one()
  end

  @impl true
  def lock(id) do
    from(n in existing(id.value), lock: "FOR UPDATE") |> Repo.one() |> to_domain()
  end

  @impl true
  def list do
    from(n in NetworkSchema, where: is_nil(n.importing_job), order_by: n.id)
    |> Repo.all()
    |> Enum.map(&NetworkSchema.to_domain/1)
  end

  defp existing(id), do: from(n in NetworkSchema, where: n.id == ^id and is_nil(n.importing_job))

  defp to_domain(nil), do: nil
  defp to_domain(row), do: NetworkSchema.to_domain(row)
end
