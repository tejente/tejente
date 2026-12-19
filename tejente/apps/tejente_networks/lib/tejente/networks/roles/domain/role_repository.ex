defmodule Tejente.Networks.Roles.Domain.RoleRepository do
  @moduledoc "Port for the role catalog: one role per (network, id)."
  alias Tejente.Networks.Roles.Domain.Role

  @callback save(Role.t()) :: :ok | {:error, term()}
  @callback update(Role.t()) :: :ok | {:error, :not_found}
  @callback get(network_id :: String.t(), id :: String.t()) :: Role.t() | nil
  @doc "`get/2` locking the role until the transaction ends, so that changes to it go one after another."
  @callback get_locked(network_id :: String.t(), id :: String.t()) :: Role.t() | nil
  @doc "The catalog of a network, by name."
  @callback list(network_id :: String.t()) :: [Role.t()]
  @callback delete(network_id :: String.t(), id :: String.t()) :: :ok | {:error, :not_found}
  @callback delete_all(network_id :: String.t()) :: :ok

  # -- the matrix (ADR-065) -----------------------------------------------------
  @callback cells(network_id :: String.t()) :: %{{String.t(), String.t()} => String.t()}
  @callback put_cell(String.t(), role_id :: String.t(), area_id :: String.t(), String.t() | nil) ::
              :ok
  @callback visibility(network_id :: String.t()) :: %{String.t() => String.t()}
  @callback put_visibility(String.t(), area_id :: String.t(), String.t() | nil) :: :ok

  # -- history (RP10) -----------------------------------------------------------
  @doc "Keeps who changed what of a role; a repeated `request_id` is `{:error, :duplicate_request}`."
  @callback record(entry :: map()) :: :ok | {:error, :duplicate_request}
  @callback request(network_id :: String.t(), request_id :: String.t()) :: map() | nil
  @doc "The history of a role, newest first."
  @callback history(network_id :: String.t(), role_id :: String.t(), limit :: pos_integer()) ::
              [map()]
end
