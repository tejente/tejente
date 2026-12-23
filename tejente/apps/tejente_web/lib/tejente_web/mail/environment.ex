defmodule TejenteWeb.Mail.Environment do
  @moduledoc """
  What a release reads of the mail from the variables of the server (ML1, ML3, ADR-113), for
  `config/runtime.exs`. `RESEND_API_KEY` chooses Resend and any `TEJENTE_SMTP_*` variable chooses SMTP, whose
  `TEJENTE_SMTP_HOST` is then required; both at once are refused, and so is a missing or invalid value. An error
  names variables and never repeats what one holds.
  """
  alias TejenteWeb.Mail.Smtp.Message

  @smtp ~w(TEJENTE_SMTP_HOST TEJENTE_SMTP_PORT TEJENTE_SMTP_USERNAME TEJENTE_SMTP_PASSWORD TEJENTE_SMTP_TLS)

  @doc "`env` answers the value of a variable, or `nil` when it is unset or empty."
  @spec read((String.t() -> String.t() | nil)) :: {:ok, keyword()} | {:error, String.t()}
  def read(env) do
    case {env.("RESEND_API_KEY"), Enum.filter(@smtp, env)} do
      {nil, []} ->
        {:ok,
         [
           adapter: TejenteWeb.Mail.None,
           public_url: env.("TEJENTE_PUBLIC_URL"),
           # nothing is sent: the system check reads it to name only the variables still missing (ON6)
           from: env.("TEJENTE_MAIL_FROM")
         ]}

      {key, []} ->
        resend(key, env)

      {nil, set} ->
        smtp(set, env)

      {_key, [first | _]} ->
        {:error, "Set RESEND_API_KEY or #{first} (SMTP), not both: the mail has one provider"}
    end
  end

  defp resend(key, env) do
    with {:ok, from} <- required(env, "TEJENTE_MAIL_FROM", "a sender verified in Resend"),
         {:ok, url} <- required(env, "TEJENTE_PUBLIC_URL", "used in the links of the e-mails") do
      {:ok, [adapter: TejenteWeb.Mail.Resend, api_key: key, from: from, public_url: url]}
    end
  end

  defp smtp(set, env) do
    with {:ok, host} <- required(env, "TEJENTE_SMTP_HOST", "the SMTP server"),
         :ok <- valid_host(host),
         {:ok, port} <- port(env.("TEJENTE_SMTP_PORT")),
         {:ok, tls} <- tls(env.("TEJENTE_SMTP_TLS"), port),
         {:ok, username, password} <- login(env),
         {:ok, from} <- required(env, "TEJENTE_MAIL_FROM", "the sender of the e-mails"),
         :ok <- valid_sender(from),
         {:ok, url} <- required(env, "TEJENTE_PUBLIC_URL", "used in the links of the e-mails"),
         :ok <- valid_url(url) do
      {:ok,
       [
         adapter: TejenteWeb.Mail.Smtp,
         host: host,
         port: port,
         tls: tls,
         username: username,
         password: password,
         from: from,
         public_url: url,
         variables: set
       ]}
    end
  end

  defp required(env, name, what) do
    case env.(name) do
      nil -> {:error, "#{name} is missing (#{what})"}
      value -> {:ok, value}
    end
  end

  defp valid_host(host) do
    if Regex.match?(~r/\A[A-Za-z0-9._-]+\z/, host),
      do: :ok,
      else: {:error, "TEJENTE_SMTP_HOST is not valid: only the name of the server, with no port"}
  end

  defp port(nil), do: {:ok, 587}

  defp port(value) do
    case Integer.parse(value) do
      {port, ""} when port in 1..65_535 -> {:ok, port}
      _ -> {:error, "TEJENTE_SMTP_PORT is not valid: a number from 1 to 65535"}
    end
  end

  defp tls(nil, 465), do: {:ok, :tls}
  defp tls(nil, _port), do: {:ok, :starttls}
  defp tls("tls", _port), do: {:ok, :tls}
  defp tls("starttls", _port), do: {:ok, :starttls}
  defp tls(_, _), do: {:error, "TEJENTE_SMTP_TLS is not valid: tls or starttls"}

  defp login(env) do
    case {env.("TEJENTE_SMTP_USERNAME"), env.("TEJENTE_SMTP_PASSWORD")} do
      {nil, nil} ->
        {:ok, nil, nil}

      {username, password} when is_binary(username) and is_binary(password) ->
        {:ok, username, password}

      {nil, _} ->
        {:error,
         "TEJENTE_SMTP_USERNAME is missing (set it with TEJENTE_SMTP_PASSWORD, or neither)"}

      {_, nil} ->
        {:error,
         "TEJENTE_SMTP_PASSWORD is missing (set it with TEJENTE_SMTP_USERNAME, or neither)"}
    end
  end

  defp valid_sender(from) do
    case Message.sender(from) do
      {:ok, _} ->
        :ok

      :error ->
        {:error, "TEJENTE_MAIL_FROM is not valid: address@domain or Name <address@domain>"}
    end
  end

  defp valid_url(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host}
      when scheme in ["http", "https"] and host not in [nil, ""] ->
        :ok

      _ ->
        {:error, "TEJENTE_PUBLIC_URL is not valid: https://your-domain"}
    end
  end
end
