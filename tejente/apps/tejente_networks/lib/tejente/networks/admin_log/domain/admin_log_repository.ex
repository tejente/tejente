defmodule Tejente.Networks.AdminLog.Domain.AdminLogRepository do
  @moduledoc "Port of the admin log. It only grows: there is no way to change or delete an entry."
  alias Tejente.Networks.AdminLog.Domain.Entry

  @doc "Appends an entry. One with a `source_id` already stored in its network is ignored."
  @callback record(Entry.t()) :: :ok | {:error, term()}

  @doc "The entry `id` of `network_id`, or nil."
  @callback get(String.t(), pos_integer()) :: map() | nil

  @doc """
  The entries of a network, newest first (`at`, then `id`). Filters: `actor_id` (who did it or on whom),
  `event`, `from` and `until` (inclusive), `before` (`%{at, id}`: only older ones) and `limit`.
  """
  @callback list(String.t(), map()) :: [map()]
end
