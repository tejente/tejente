defmodule TejenteWeb.Setup.LastRun do
  @moduledoc """
  WB23: what the last system check of each sign-in said, for the tile of the menu of the instance. Kept in
  memory, by a digest of the session token: a restart or another sign-in starts with none, and several
  servers keep their own.
  """
  use Agent

  @type summary :: %{ok: non_neg_integer(), total: pos_integer()}

  def start_link(_opts), do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  @doc "The key of the sign-in of `session`."
  @spec key(map()) :: binary()
  def key(session), do: :crypto.hash(:sha256, to_string(session["user_token"]))

  @doc "Keeps what the run of `key` said; `:failed`, a run that could not be made, forgets it."
  @spec put(binary(), [map()] | :failed) :: :ok
  def put(key, :failed), do: Agent.update(__MODULE__, &Map.delete(&1, key))

  def put(key, results) when is_list(results) do
    summary = %{ok: Enum.count(results, &(&1.status == :ok)), total: length(results)}
    # only who administers the instance is ever a key, so the map stays small
    Agent.update(__MODULE__, &Map.put(&1, key, summary))
  end

  @spec get(binary()) :: summary() | nil
  def get(key), do: Agent.get(__MODULE__, &Map.get(&1, key))
end
