defmodule Tejente.Networks.Settings.Application.RecordNetworkMailDelivery do
  @moduledoc """
  ML7: how the last message sent with the mail of a network went, for its administrator to see. Only for the
  system actor, after the message was sent. `input`: `actor`, `network`, `revision` (of the configuration
  used) and `result`: `:ok` or `{:failed, reason}` with a reason of ML3 or `:unreadable`.
  """
  @reasons ~w(cannot_connect encryption credentials_refused sender_or_recipient_refused timeout other
              unreadable)a

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps())

  def run(%{actor: %{kind: :system}} = input, deps) do
    case input.result do
      :ok ->
        deps.mail_settings.clear_failure(input.network, input.revision)

      {:failed, reason} ->
        reason = if reason in @reasons, do: reason, else: :other

        deps.mail_settings.mark_failed(
          input.network,
          input.revision,
          deps.clock.utc_now(),
          Atom.to_string(reason)
        )
    end
  end

  def run(_input, _deps), do: {:error, {:forbidden, :system}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
