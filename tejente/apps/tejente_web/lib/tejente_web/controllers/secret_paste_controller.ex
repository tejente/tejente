defmodule TejenteWeb.SecretPasteController do
  @moduledoc """
  The public paste page of a requested secret (OS22-OS25, OS31, ADR-104). `GET /s/paste` is an empty page: the
  network and the token travel after `#`. Its script posts them, with the PIN and the text, in the body
  (`token`, `pin` and `secret_value` are filtered from the logs). The page reads nothing back: whoever holds the
  link can write once and never read.

  The text is taken out of the parameters before the action runs and kept behind a function, so that no crash
  report, error or inspection of the connection can print it. Every dead link (used, expired, cancelled,
  unknown, of a network or a requester that no longer serves it) answers the same.
  """
  use TejenteWeb, :controller

  alias Tejente.Knowledge.Secrets.Application.{OpenPaste, Paste, RequestPastePin}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias TejenteWeb.{ClientIp, Mail, PubSubRelay, SecretLink, SecretSender}
  alias TejenteWeb.Mail.{SecretPastedMail, SecretPinMail}

  plug :hide_text when action == :submit

  def show(conn, _params) do
    render(conn, :show, lang: Gettext.get_locale(TejenteWeb.Gettext))
  end

  def open(conn, params) do
    with {:ok, deps, network} <- SecretLink.context(params["network"]),
         {:ok, view} <- OpenPaste.run(deps, %{token: params["token"]}),
         {:ok, requester} <- SecretSender.find(view.owner_user_id, view.owner, network) do
      render(conn, :details, request: view, requester: requester)
    else
      _ -> refuse(conn, :gone)
    end
  end

  def pin(conn, params) do
    with {:ok, deps, network} <- SecretLink.context(params["network"]),
         :ok <- mail(network),
         {:ok, %{delivery: delivery}} <-
           RequestPastePin.run(deps, %{token: params["token"], ip: ClientIp.of(conn)}),
         {:ok, requester} <-
           SecretSender.find(delivery.owner_user_id, delivery.owner, network) do
      send_pin(network, delivery, requester)

      json(conn, %{
        message:
          gettext("We have sent a PIN to the address the requester wrote. It lasts 10 minutes.")
      })
    else
      {:error, %DomainError{code: code}} -> refuse(conn, code)
      :no_mail -> refuse(conn, :no_mail)
      :error -> refuse(conn, :gone)
    end
  end

  def submit(conn, params) do
    input = %{token: params["token"], pin: params["pin"], content: conn.private.secret_text}

    with {:ok, deps, network} <- SecretLink.context(params["network"]),
         # the person who asked still acts in the network under that name
         {:ok, view} <- OpenPaste.check(deps, %{token: params["token"]}),
         {:ok, requester} <- SecretSender.find(view.owner_user_id, view.owner, network),
         {:ok, _pasted} <- Paste.run(deps, input) do
      told(network, requester)

      json(conn, %{
        message:
          gettext("Sent. Only who asked for it can read it, once. You can close this page.")
      })
    else
      {:error, %DomainError{code: code}} -> refuse(conn, code)
      :error -> refuse(conn, :gone)
    end
  end

  defp hide_text(conn, _opts) do
    {text, params} = Map.pop(conn.params, "secret_value")

    %{conn | params: params, body_params: Map.delete(conn.body_params, "secret_value")}
    |> put_private(:secret_text, fn -> text end)
  end

  defp mail(network), do: if(Mail.enabled_for?(network), do: :ok, else: :no_mail)

  # ML2: after the use case returned, outside the request. Never logged.
  defp send_pin(network, %{to: to, pin: pin}, requester) do
    Mail.deliver_later_for(
      network,
      SecretPinMail.build(%{
        to: to,
        pin: pin,
        sender: requester,
        asking: true,
        locale: Mail.recipient_locale(to, Gettext.get_locale(TejenteWeb.Gettext))
      })
    )
  end

  # OS28: the open screens of the requester refresh, and with mail they are written to.
  defp told(network, %{email: email, network_name: name}) do
    PubSubRelay.network_changed(network)

    if Mail.enabled_for?(network) do
      Mail.deliver_later_for(
        network,
        SecretPastedMail.build(%{
          to: email,
          network_name: name,
          locale: Mail.recipient_locale(email, Gettext.get_locale(TejenteWeb.Gettext))
        })
      )
    end
  end

  defp refuse(conn, code) do
    {status, message} = refusal(code)

    conn
    |> put_status(status)
    |> json(%{error: code, message: message})
  end

  defp refusal(:invalid_pin),
    do: {403, gettext("The PIN is not valid. It may have expired: ask for another one.")}

  defp refusal(:rate_limited),
    do: {429, gettext("Too many PINs have been asked for. Wait a while and try again.")}

  defp refusal(:no_mail),
    do: {503, gettext("This installation cannot send e-mail now, so there is no PIN.")}

  defp refusal(:secrets_unavailable),
    do: {503, gettext("This server cannot keep secrets now. Nothing has been stored.")}

  # the PIN of a request without one, or a text that does not fit
  defp refusal(:invalid_input),
    do: {422, gettext("Write the secret: text of at most 10 KB.")}

  defp refusal(_gone),
    do:
      {404,
       gettext(
         "This link does not work. It may have been used, cancelled or have expired, or be incomplete."
       )}
end
