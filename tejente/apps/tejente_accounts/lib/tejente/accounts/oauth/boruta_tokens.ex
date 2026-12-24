defmodule Tejente.Accounts.OAuth.BorutaTokens do
  @moduledoc """
  The tokens Boruta issued, as far as revoking an agent needs them (OA8, request 12): every access and refresh
  token of one client for one person in one network. The network is the scope `net:<slug>` of the token, so
  the same agent connected to another network keeps its own.
  """
  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @doc "Revokes them: how many tokens were found."
  @spec revoke_all(String.t(), String.t(), String.t()) :: non_neg_integer()
  def revoke_all(client_id, user_id, network) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT value FROM oauth_tokens
        WHERE client_id = $1 AND sub = $2 AND (' ' || scope || ' ') LIKE $3
          AND (revoked_at IS NULL OR refresh_token_revoked_at IS NULL)
        """,
        [Ecto.UUID.dump!(client_id), user_id, "% net:#{like(network)} %"]
      )

    for [value] <- rows, do: revoke(value)

    # what the adapter did not reach (an expired token it will not load) is closed all the same
    Repo.query!(
      """
      UPDATE oauth_tokens SET revoked_at = COALESCE(revoked_at, now() AT TIME ZONE 'utc'),
        refresh_token_revoked_at = COALESCE(refresh_token_revoked_at, now() AT TIME ZONE 'utc')
      WHERE client_id = $1 AND sub = $2 AND (' ' || scope || ' ') LIKE $3
      """,
      [Ecto.UUID.dump!(client_id), user_id, "% net:#{like(network)} %"]
    )

    length(rows)
  end

  @doc """
  Removes every token of a person (OR15). They are revoked first: Boruta answers from a memory of its own, which
  only revoking clears.
  """
  @spec delete_all(String.t()) :: :ok
  def delete_all(user_id) do
    # one whose client is gone is in no memory: Boruta cannot even load it
    %{rows: rows} =
      Repo.query!("SELECT value FROM oauth_tokens WHERE sub = $1 AND client_id IS NOT NULL", [
        user_id
      ])

    for [value] <- rows, is_binary(value), do: revoke(value)
    Repo.query!("DELETE FROM oauth_tokens WHERE sub = $1", [user_id])
    :ok
  end

  defp revoke(value) do
    case Boruta.AccessTokensAdapter.get_by(value: value) do
      %Boruta.Oauth.Token{} = token ->
        Boruta.AccessTokensAdapter.revoke(token)
        Boruta.AccessTokensAdapter.revoke_refresh_token(token)

      _ ->
        :ok
    end
  end

  # `_` and `%` mean something to LIKE; a network id never has them, but a bad one must not widen the match.
  defp like(network), do: String.replace(network, ["\\", "%", "_"], fn c -> "\\" <> c end)
end
