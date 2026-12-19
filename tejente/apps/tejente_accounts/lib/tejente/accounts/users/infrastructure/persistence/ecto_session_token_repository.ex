defmodule Tejente.Accounts.Users.Infrastructure.Persistence.EctoSessionTokenRepository do
  @moduledoc "Ecto adapter of `SessionTokenRepository`."
  @behaviour Tejente.Accounts.Users.Domain.SessionTokenRepository
  import Ecto.Query

  alias Tejente.Accounts.Shared.Infrastructure.Repo
  alias Tejente.Accounts.Users.Domain.SessionToken
  alias Tejente.Accounts.Users.Infrastructure.Persistence.SessionTokenSchema

  @impl true
  def insert(session) do
    case Repo.insert(struct!(SessionTokenSchema, Map.from_struct(session))) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def user_id(token_hash, context, valid_since) do
    Repo.one(
      from t in SessionTokenSchema,
        where:
          t.token_hash == ^token_hash and t.context == ^context and t.inserted_at > ^valid_since,
        select: t.user_id
    )
  end

  @impl true
  def list(user_id, context, valid_since) do
    Repo.all(
      from t in SessionTokenSchema,
        where: t.user_id == ^user_id and t.context == ^context and t.inserted_at > ^valid_since,
        order_by: [desc: t.inserted_at]
    )
    |> Enum.map(
      &struct!(
        SessionToken,
        Map.take(&1, [:token_hash, :user_id, :context, :inserted_at, :user_agent])
      )
    )
  end

  @impl true
  def delete_for_user(user_id, token_hash) do
    {n, _} =
      Repo.delete_all(
        from t in SessionTokenSchema, where: t.token_hash == ^token_hash and t.user_id == ^user_id
      )

    if n == 1, do: :ok, else: {:error, :not_found}
  end

  @impl true
  def delete_context(user_id, context) do
    Repo.delete_all(
      from t in SessionTokenSchema, where: t.user_id == ^user_id and t.context == ^context
    )

    :ok
  end

  @impl true
  def delete_all(user_id, nil) do
    Repo.delete_all(from t in SessionTokenSchema, where: t.user_id == ^user_id)
    :ok
  end

  def delete_all(user_id, except) do
    Repo.delete_all(
      from t in SessionTokenSchema, where: t.user_id == ^user_id and t.token_hash != ^except
    )

    :ok
  end

  @impl true
  def delete(token_hash) do
    Repo.delete_all(from t in SessionTokenSchema, where: t.token_hash == ^token_hash)
    :ok
  end
end
