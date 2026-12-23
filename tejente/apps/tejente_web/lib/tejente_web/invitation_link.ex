defmodule TejenteWeb.InvitationLink do
  @moduledoc """
  What the web does once an invitation is saved (ML2): it builds the public link and tries to e-mail
  it. The link is also shown once on the screen, so it can be passed on by any channel when the
  installation has no mail configured (accounts are created only from invitations, AUTH11).
  """
  alias TejenteWeb.Mail
  alias TejenteWeb.Mail.InvitationMail

  @type sent :: %{
          email: String.t(),
          link: String.t() | nil,
          mail: :sent | :unavailable | :failed
        }

  @spec deliver(map(), String.t(), String.t()) :: sent()
  def deliver(invitation, token, network_name) do
    link = url(token)

    mail =
      case Mail.deliver_for(
             invitation.network_id,
             InvitationMail.build(%{
               email: invitation.email,
               network_name: network_name,
               actor_id: invitation.actor_id,
               link: link,
               expires_at: invitation.expires_at,
               # the recipient's language if they have an account, else the one of whoever invites
               locale: Mail.recipient_locale(invitation.email)
             })
           ) do
        :ok -> :sent
        {:error, :mail_unavailable} -> :unavailable
        {:error, :mail_failed} -> :failed
      end

    %{email: invitation.email, link: link, mail: mail}
  end

  @doc """
  AUTH22: as `deliver/3`, for whoever invites as the instance: the link comes back only when no mail is
  configured. With mail, a failure says so and the link stays nowhere.
  """
  @spec deliver_as_instance(map(), String.t(), String.t()) :: sent()
  def deliver_as_instance(invitation, token, network_name) do
    case deliver(invitation, token, network_name) do
      %{mail: :unavailable} = sent -> sent
      sent -> %{sent | link: nil}
    end
  end

  @doc "The public link of an invitation token."
  @spec url(String.t()) :: String.t()
  def url(token) do
    base =
      if Mail.public_url() == "", do: TejenteWeb.Endpoint.url(), else: Mail.public_url()

    base <> "/invitations/" <> token
  end
end
