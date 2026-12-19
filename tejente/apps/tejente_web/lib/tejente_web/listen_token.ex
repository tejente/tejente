defmodule TejenteWeb.ListenToken do
  @moduledoc """
  The token of a listener (MC18, MC21): signed with a salt of its own, so no other signed link takes
  it and it takes none. It carries no permissions: only whose inbox to look at (`network`, `user_id`,
  `key_id`: an API key or an OAuth connection), from when (`since`) and until when (`expires_at`).
  """
  alias TejenteWeb.Endpoint

  @salt "mcp listen"
  @max_minutes 60

  def max_minutes, do: @max_minutes

  @spec sign(map()) :: String.t()
  def sign(%{network: _, user_id: _, key_id: _, since: _, expires_at: _} = claims),
    do: Phoenix.Token.sign(Endpoint, @salt, claims)

  @spec verify(String.t()) :: {:ok, map()} | {:error, :expired | :invalid}
  def verify(token) do
    case Phoenix.Token.verify(Endpoint, @salt, token, max_age: @max_minutes * 60) do
      {:ok, claims} -> alive(claims)
      {:error, :expired} -> {:error, :expired}
      {:error, _} -> {:error, :invalid}
    end
  end

  defp alive(claims) do
    if DateTime.compare(claims.expires_at, DateTime.utc_now()) == :gt,
      do: {:ok, claims},
      else: {:error, :expired}
  end
end
