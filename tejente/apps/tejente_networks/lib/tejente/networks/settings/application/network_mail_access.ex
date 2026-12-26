defmodule Tejente.Networks.Settings.Application.NetworkMailAccess do
  @moduledoc false
  # Shared by the use cases of the mail of a network (ML5).
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Settings.Domain.MailSettings

  # an administrator by membership, signed in: never an agent key (the secret does not go through the chat of an
  # agent) and never the instance account, which has no membership
  def admin(%{actor: %{kind: :user}} = input, deps), do: Invitations.admin_of(input, deps)
  def admin(_input, _deps), do: {:error, {:forbidden, :network_admin}}

  @doc "`{:ok, plain}`, `:none` when it has no secret, or `:error` when it cannot be read."
  def secret(nil, _deps), do: :none
  def secret(%MailSettings{secret: nil}, _deps), do: :none

  def secret(%MailSettings{} = settings, deps),
    do: deps.mail_cipher.decrypt(settings.network_id, settings.secret)

  @doc "What the web needs to send with `settings`; the secret is wrapped so that nothing prints it."
  def delivery(%MailSettings{} = settings, plain) do
    settings
    |> Map.take([:provider, :from, :host, :port, :encryption, :username])
    |> Map.merge(%{secret: fn -> plain end, revision: settings.updated_at})
  end

  @doc "One entry of the admin log: who and which provider, with no value of the configuration."
  def log(deps, network, caller, what, provider) do
    Invitations.log(deps, network, %{
      event: "settings.changed",
      by: caller.actor_id,
      detail: %{"mail" => what, "provider" => provider}
    })
  end
end
