defmodule TejenteWeb.SecretPickupController do
  @moduledoc """
  The public pickup of a one-time secret (OS13-OS18, ADR-103). `GET /s` is an empty page: the network, the
  token and the key travel after `#`, which no server sees. Its script posts the network and the token in the
  body (`token` and `pin` are filtered from the logs) and keeps the key to itself.

  Nothing is consumed until `reveal`. Every dead link (used, expired, cancelled, unknown, of a network or a
  sender that no longer serves it) answers the same. A plain page with its own script and no LiveView: joining
  one sends the address of the page to the server, fragment included.
  """
  use TejenteWeb, :controller

  alias Tejente.Knowledge.Secrets.Application.{Open, RequestPin, Reveal}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias TejenteWeb.{ClientIp, Composition, Mail, SecretSender}
  alias TejenteWeb.Mail.SecretPinMail

  def show(conn, _params) do
    render(conn, :show, lang: Gettext.get_locale(TejenteWeb.Gettext))
  end

  def open(conn, params) do
    with {:ok, deps, network} <- context(params["network"]),
         {:ok, view} <- Open.run(deps, %{token: params["token"]}),
         {:ok, sender} <- SecretSender.find(view.owner_user_id, view.owner, network) do
      render(conn, :details, secret: view, sender: sender)
    else
      _ -> refuse(conn, :gone)
    end
  end

  def pin(conn, params) do
    with :ok <- mail(),
         {:ok, deps, network} <- context(params["network"]),
         {:ok, %{delivery: delivery}} <-
           RequestPin.run(deps, %{token: params["token"], ip: ClientIp.of(conn)}),
         {:ok, sender} <-
           SecretSender.find(delivery.owner_user_id, delivery.owner, network) do
      send_pin(delivery, sender)

      json(conn, %{
        message:
          gettext("We have sent a PIN to the address the sender wrote. It lasts 10 minutes.")
      })
    else
      {:error, %DomainError{code: code}} -> refuse(conn, code)
      :no_mail -> refuse(conn, :no_mail)
      :error -> refuse(conn, :gone)
    end
  end

  def reveal(conn, params) do
    with {:ok, deps, network} <- context(params["network"]),
         {:ok, content} <-
           Reveal.run(deps, %{token: params["token"], pin: params["pin"]}) do
      json(conn, %{
        network: network,
        ciphertext: Base.url_encode64(content.ciphertext, padding: false),
        iv: Base.url_encode64(content.iv, padding: false)
      })
    else
      {:error, %DomainError{code: code}} -> refuse(conn, code)
      :error -> refuse(conn, :gone)
    end
  end

  defp context(network) when is_binary(network) and byte_size(network) <= 63 do
    case Composition.load_config(network) do
      {:ok, config, _status} -> {:ok, Composition.deps(network, config), network}
      _ -> :error
    end
  end

  defp context(_network), do: :error

  defp mail, do: if(Mail.enabled?(), do: :ok, else: :no_mail)

  # ML2: after the use case returned, outside the request. Never logged.
  defp send_pin(%{to: to, pin: pin}, sender) do
    Mail.deliver_later(
      SecretPinMail.build(%{
        to: to,
        pin: pin,
        sender: sender,
        locale: Mail.recipient_locale(to, Gettext.get_locale(TejenteWeb.Gettext))
      })
    )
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

  defp refusal(:invalid_input), do: {422, gettext("This secret does not ask for a PIN.")}

  defp refusal(_gone),
    do:
      {404,
       gettext(
         "This link does not work. It may have been used, cancelled or have expired, or be incomplete."
       )}
end
