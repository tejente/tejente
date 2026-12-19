defmodule Tejente.Networks.Settings.Domain.SettingsRepository do
  @moduledoc "Port for the settings of a network."
  alias Tejente.Networks.Settings.Domain.Settings

  @callback save(Settings.t()) :: :ok | {:error, term()}
  @callback search(network_id :: String.t()) :: Settings.t() | nil
  @doc "Replaces areas and retired ids only if the stored version is `expected_version`; the version goes up by one."
  @callback update_if_version(Settings.t(), expected_version :: integer()) ::
              :ok | {:error, :stale_settings}
  @callback delete(network_id :: String.t()) :: :ok
  @doc "Changes only the network-wide fields given (`description`, `default_ttl`, `default_level`, `escalation_deadline`, `expiry_warning`); `nil` clears one."
  @callback update_network_settings(network_id :: String.t(), changes :: map()) :: :ok
  @doc "Changes only the sharing flags given (`show_member_emails`, `email_document_notices`)."
  @callback update_sharing(network_id :: String.t(), flags :: map()) :: :ok
end
