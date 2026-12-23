defmodule Tejente.Networks.Settings.Domain.MailSettingsRepository do
  @moduledoc "Port for the mail of a network: at most one row per network."
  alias Tejente.Networks.Settings.Domain.MailSettings

  @callback get(network_id :: String.t()) :: MailSettings.t() | nil
  @callback list() :: [MailSettings.t()]
  @doc "Inserts or replaces the row of the network; a saved row has no failure."
  @callback save(MailSettings.t()) :: :ok
  @callback delete(network_id :: String.t()) :: :ok
  @doc "Keeps when and why it failed, unless the row was saved again since `revision`."
  @callback mark_failed(
              String.t(),
              revision :: DateTime.t(),
              at :: DateTime.t(),
              reason :: String.t()
            ) ::
              :ok
  @doc "Forgets the failure, unless the row was saved again since `revision`."
  @callback clear_failure(String.t(), revision :: DateTime.t()) :: :ok
end
