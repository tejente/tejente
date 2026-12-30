defmodule TejenteWeb.Mail do
  @moduledoc """
  Outgoing e-mail of the web (ML1, ML2, ML3). A port whose adapters are `Mail.Resend` when a key is
  configured, `Mail.Smtp` when a server is, and `Mail.None` otherwise (the screens then show the link to
  copy). The web sends **after** the use case committed, never inside a transaction, and never puts a token in
  an event or in the log.

  `config :tejente_web, #{inspect(__MODULE__)}, adapter:, from:, public_url:` and what the adapter needs
  (`Mail.Environment` builds it from the variables of the server; for Resend, `api_key:`, and `post:` for
  tests: `(url, headers, body) -> {:ok, status, body} | {:error, reason}`).
  """
  alias Tejente.Shared.ReadGroup

  require Logger

  @type message :: %{to: String.t(), subject: String.t(), text: String.t(), html: String.t()}

  @callback deliver(message(), keyword()) :: :ok | {:error, :mail_unavailable | :mail_failed}

  @typedoc "Why a delivery failed (ML3): a closed list, with no text of the server."
  @type reason ::
          :cannot_connect
          | :encryption
          | :credentials_refused
          | :sender_or_recipient_refused
          | :timeout
          | :other

  @doc "Like `deliver/2`, answering the reason of a failure (ML4)."
  @callback check_delivery(message(), keyword()) :: :ok | {:error, :mail_unavailable | reason()}

  @optional_callbacks check_delivery: 2

  @spec deliver(message()) :: :ok | {:error, :mail_unavailable | :mail_failed}
  def deliver(message) do
    ReadGroup.external!("the mailer")
    config = config()
    adapter = config[:adapter] || TejenteWeb.Mail.None
    adapter.deliver(message, config)
  end

  @doc """
  Sends the message and, when it fails, says which of the reasons it was (ML4). It never raises: what a
  provider or a crash says may carry a secret.
  """
  @spec check_delivery(message()) :: :ok | {:error, :mail_unavailable | reason()}
  def check_delivery(message) do
    ReadGroup.external!("the mailer")
    config = config()
    adapter = config[:adapter] || TejenteWeb.Mail.None

    if Code.ensure_loaded?(adapter) and function_exported?(adapter, :check_delivery, 2) do
      adapter.check_delivery(message, config)
    else
      case adapter.deliver(message, config) do
        {:error, :mail_failed} -> {:error, :other}
        answer -> answer
      end
    end
  rescue
    exception ->
      Logger.warning("mail not sent: #{inspect(exception.__struct__)}")
      {:error, :other}
  catch
    _, _ -> {:error, :other}
  end

  @doc """
  What is configured, as it may be shown (ML4): of the key, the user and the password only whether they are
  set.
  """
  @spec summary() :: %{
          provider: :resend | :smtp | :console | :none | :other,
          from: String.t() | nil,
          host: String.t() | nil,
          port: non_neg_integer() | nil,
          key?: boolean(),
          username?: boolean(),
          password?: boolean()
        }
  def summary do
    config = config()

    provider =
      case config[:adapter] || TejenteWeb.Mail.None do
        TejenteWeb.Mail.Resend -> :resend
        TejenteWeb.Mail.Smtp -> :smtp
        TejenteWeb.Mail.Console -> :console
        TejenteWeb.Mail.None -> :none
        _ -> :other
      end

    %{
      provider: provider,
      from: config[:from],
      host: config[:host],
      port: config[:port],
      key?: config[:api_key] not in [nil, ""],
      username?: config[:username] not in [nil, ""],
      password?: config[:password] not in [nil, ""]
    }
  end

  @doc """
  Sends the message **outside the caller**: a `Task` under `TejenteWeb.MailTasks`, so the caller
  (a request) takes the same time whether there is a mail to send or not. A person must not be able to tell
  who has an account by how long the answer took. A failure is logged without the message and never reaches
  the caller. Returns `:ok` at once.
  """
  @spec deliver_later(message()) :: :ok
  def deliver_later(message) do
    {:ok, _pid} =
      Task.Supervisor.start_child(TejenteWeb.MailTasks, fn ->
        deliver_quietly(fn -> deliver(message) end)
      end)

    :ok
  end

  defp deliver_quietly(send) do
    case send.() do
      :ok -> :ok
      {:error, reason} -> Logger.warning("mail not sent: #{inspect(reason)}")
    end
  rescue
    exception -> Logger.warning("mail not sent: #{inspect(exception.__struct__)}")
  end

  @doc "Whether mail can be sent at all (the screens say so before offering it)."
  def enabled?,
    do: (config()[:adapter] || TejenteWeb.Mail.None) != TejenteWeb.Mail.None

  @doc """
  The variables that hold the configuration of the provider and its sender: what the screens say to remove
  to turn mail off. For SMTP, those the server was started with.
  """
  @spec variables() :: [String.t()]
  def variables do
    config = config()

    provider =
      if config[:adapter] == TejenteWeb.Mail.Smtp,
        do: config[:variables] || ["TEJENTE_SMTP_HOST"],
        else: ["RESEND_API_KEY"]

    provider ++ ["TEJENTE_MAIL_FROM"]
  end

  @doc "Whether a message of `network` can be sent: by its own mail or by the one of the instance (ML7)."
  @spec enabled_for?(String.t()) :: boolean()
  defdelegate enabled_for?(network), to: TejenteWeb.Mail.NetworkMail, as: :enabled?

  @doc "`deliver/1` for a message of a network: by its own mail first (ML7)."
  @spec deliver_for(String.t(), message()) :: :ok | {:error, :mail_unavailable | :mail_failed}
  defdelegate deliver_for(network, message), to: TejenteWeb.Mail.NetworkMail, as: :deliver

  @doc "`deliver_later/1` for a message of a network (ML7)."
  @spec deliver_later_for(String.t(), message()) :: :ok
  def deliver_later_for(network, message) do
    {:ok, _pid} =
      Task.Supervisor.start_child(TejenteWeb.MailTasks, fn ->
        deliver_quietly(fn -> deliver_for(network, message) end)
      end)

    :ok
  end

  @doc "Base of absolute links: `public_url` without a trailing slash."
  def public_url, do: config()[:public_url] |> to_string() |> String.trim_trailing("/")

  @doc """
  Runs `fun` with `locale` as the language of Gettext and puts the previous one back afterwards, so a mail
  written in the language of its recipient never changes the language of the process that sends it. A
  `locale` that is `nil` or not supported leaves the language of the process.
  """
  @spec in_locale(String.t() | nil, (-> result)) :: result when result: term()
  def in_locale(locale, fun) do
    case TejenteWeb.Locale.supported_code(locale) do
      nil -> fun.()
      code -> Gettext.with_locale(TejenteWeb.Gettext, code, fun)
    end
  end

  @doc """
  The language to write a mail to `email` in (I18N2): the one its account chose, when it has an account and a
  language; otherwise `fallback` (the language of whoever invites, or of the request), or the process's.
  """
  @spec recipient_locale(String.t() | nil, String.t() | nil) :: String.t()
  def recipient_locale(email, fallback \\ nil) do
    {:ok, locale} =
      Tejente.Accounts.Users.Application.FindLocaleByEmail.run(%{
        actor: Tejente.Shared.Actor.system(),
        email: email
      })

    chosen = TejenteWeb.Locale.supported_code(locale)

    chosen || TejenteWeb.Locale.supported_code(fallback) ||
      Gettext.get_locale(TejenteWeb.Gettext)
  end

  defp config, do: Application.get_env(:tejente_web, __MODULE__, [])
end

defmodule TejenteWeb.Mail.None do
  @moduledoc "No mail is configured: the caller shows the link instead."
  @behaviour TejenteWeb.Mail

  @impl true
  def deliver(_message, _config), do: {:error, :mail_unavailable}
end

defmodule TejenteWeb.Mail.Console do
  @moduledoc """
  Development only (`config/dev.exs`): writes the e-mail to the server log instead of sending it, so a PIN
  can be read on a local run. Never configured in production, where a PIN is never logged.
  """
  @behaviour TejenteWeb.Mail
  require Logger

  @impl true
  def deliver(message, _config) do
    Logger.warning("[dev mail] to=#{message.to} subject=#{message.subject}\n#{message.text}")
    :ok
  end
end

defmodule TejenteWeb.Mail.Resend do
  @moduledoc """
  Sends through Resend (`POST https://api.resend.com/emails`, bearer key). Any failure, status or timeout
  becomes `{:error, :mail_failed}`; the key and the address are never logged.
  """
  @behaviour TejenteWeb.Mail

  alias Tejente.Knowledge.Shared.Infrastructure.Http

  require Logger

  @url "https://api.resend.com/emails"

  @impl true
  def deliver(message, config) do
    case check_delivery(message, config) do
      :ok -> :ok
      {:error, _} -> {:error, :mail_failed}
    end
  end

  @impl true
  def check_delivery(message, config) do
    body =
      JSON.encode!(%{
        from: config[:from],
        to: [message.to],
        subject: message.subject,
        text: message.text,
        html: message.html
      })

    headers = [
      {"authorization", "Bearer " <> to_string(config[:api_key])},
      {"content-type", "application/json"}
    ]

    post =
      config[:post] || fn url, headers, body -> Http.post(url, headers, body, timeout: 10_000) end

    case post.(config[:url] || @url, headers, body) do
      {:ok, status, _body} when status in 200..299 ->
        :ok

      {:ok, status, _body} ->
        Logger.warning("mail refused by Resend: status #{status}")
        {:error, refusal(status)}

      {:error, reason} ->
        Logger.warning("mail not sent: #{inspect(reason)}")
        {:error, failure(reason)}
    end
  end

  # Resend answers 401 or 403 to a key it does not take, and 403 to a sender it has not verified
  defp refusal(status) when status in [401, 403], do: :credentials_refused
  defp refusal(422), do: :sender_or_recipient_refused
  defp refusal(_status), do: :other

  defp failure(:timeout), do: :timeout
  defp failure({:failed_connect, _}), do: :cannot_connect
  defp failure(_), do: :other
end

defmodule TejenteWeb.Mail.InvitationMail do
  @moduledoc """
  The invitation e-mail (ML1): plain text and HTML, the link and when it expires, in the language of the
  recipient if they have an account, else of whoever invites (I18N2): `locale`, or the one of the process.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.{Format, Mail}

  @spec build(%{
          required(:email) => String.t(),
          required(:network_name) => String.t(),
          required(:actor_id) => String.t(),
          required(:link) => String.t(),
          required(:expires_at) => DateTime.t(),
          optional(:locale) => String.t() | nil
        }) ::
          TejenteWeb.Mail.message()
  def build(
        %{
          email: email,
          network_name: network,
          actor_id: actor,
          link: link,
          expires_at: expires_at
        } = input
      ) do
    Mail.in_locale(input[:locale], fn ->
      day = Format.date(expires_at)

      %{
        to: email,
        subject: dgettext("mail", "You are invited to %{network}", network: network),
        text:
          dgettext(
            "mail",
            "You have been invited to the Tejente network “%{network}” as “%{actor}”.",
            network: network,
            actor: actor
          ) <>
            "\n\n" <>
            dgettext(
              "mail",
              "Open this link to join (it works once and expires on %{day}):",
              day: day
            ) <>
            "\n#{link}\n\n" <>
            dgettext("mail", "If you were not expecting this invitation, ignore this message.") <>
            "\n",
        html: """
        <p>#{dgettext("mail", "You have been invited to the Tejente network <strong>%{network}</strong> as <strong>%{actor}</strong>.", network: html(network), actor: html(actor))}</p>
        <p><a href="#{html(link)}">#{dgettext("mail", "Join the network")}</a></p>
        <p>#{dgettext("mail", "The link works once and expires on %{day}. If you were not expecting this invitation, ignore this message.", day: day)}</p>
        """
      }
    end)
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
