defmodule Tejente.Knowledge.AccessRequests.Domain.AccessStore do
  @moduledoc "Access requests and grants (ADR-069). Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.AccessRequests.Domain.{AccessGrant, AccessRequest}
  alias Tejente.Knowledge.Shared.Domain.Tx

  @doc "The request, or nil."
  @callback get_request(Tx.reader(), id :: String.t()) :: AccessRequest.t() | nil

  @doc "Requests of the given areas, requester and states (`nil` = any), in creation order."
  @callback list_requests(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:requester) => String.t() | nil,
              optional(:states) => [atom()] | nil
            }) :: [AccessRequest.t()]

  @callback save_request(Tx.t(), AccessRequest.t()) :: :ok

  @doc "The grant, or nil."
  @callback get_grant(Tx.reader(), id :: String.t()) :: AccessGrant.t() | nil

  @doc "Grants of the given beneficiary and states (`nil` = any), in creation order."
  @callback list_grants(Tx.reader(), %{
              optional(:beneficiary) => String.t() | nil,
              optional(:states) => [atom()] | nil
            }) :: [AccessGrant.t()]

  @callback save_grant(Tx.t(), AccessGrant.t()) :: :ok
end
