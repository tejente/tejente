defmodule TejenteWeb.ExpiryNotifier do
  @moduledoc """
  Adapter of `ExpiryNotifier` (OR13): the addresses are of `accounts` and the mail is the one of the instance, which
  is who deletes the network. The administrators see the notice in their open screens too.
  """
  @behaviour Tejente.Networks.Networks.Domain.ExpiryNotifier

  alias TejenteWeb.{Directory, Mail, PubSubRelay}
  alias TejenteWeb.Mail.NetworkExpiryMail

  @impl true
  def notify(%{network: network, name: name, user_ids: user_ids, ends_at: ends_at}) do
    PubSubRelay.network_changed(network)
    emails = user_ids |> Enum.map(&%{user_id: &1}) |> Directory.emails() |> Map.values()
    sent = Enum.map(emails, &send_to(&1, network, name, ends_at))
    if :ok in sent, do: :ok, else: :error
  end

  defp send_to(email, network, name, ends_at) do
    message =
      NetworkExpiryMail.build(%{
        email: email,
        network: network,
        network_name: name,
        ends_at: ends_at,
        locale: Mail.recipient_locale(email)
      })

    # it never raises: one address that fails does not leave the others without the notice
    with {:error, _} <- Mail.check_delivery(message), do: :error
  end
end
