defmodule Tejente.Accounts.ApiKeys.Domain.ApiKeyRepository do
  @moduledoc "Port for the ApiKey aggregate."
  alias Tejente.Accounts.ApiKeys.Domain.{ApiKey, ApiKeyId}
  alias Tejente.Accounts.Shared.Domain.UserId

  @callback save(ApiKey.t()) :: :ok | {:error, term()}
  @callback search(ApiKeyId.t()) :: ApiKey.t() | nil
  @callback search_by_prefix(String.t()) :: ApiKey.t() | nil
  @callback list_by_owner(UserId.t(), String.t() | nil) :: [ApiKey.t()]
  @doc "Every key of a network, whoever owns it."
  @callback list_by_network(String.t()) :: [ApiKey.t()]
  @doc "The keys of these owners in a network that are marked to receive handoffs."
  @callback list_available(String.t(), [UserId.t()]) :: [ApiKey.t()]
  @doc "Records the last use (no event: operational data, not a business fact)."
  @callback touch(ApiKeyId.t(), DateTime.t()) :: :ok
end
