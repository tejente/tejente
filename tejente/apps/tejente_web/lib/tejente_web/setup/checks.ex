defmodule TejenteWeb.Setup.Checks do
  @moduledoc """
  ON5, ON6, ON39: what the system check of the onboarding asks, in the order the page shows it: database and
  migrations, vault, AI, mail and public address. The database, the vault, the AI and, when configured, the
  mail are real calls; the address is read from the configuration. Only what prevents working blocks. A result carries no text of a
  provider and no setting but the public address.

  The mail is a test one to the account that asks, one per start of the server while it goes well (ON39).

  `run/1` probes in a task of `TejenteWeb.Setup.Runner`, not linked to who asks, so a page that is closed half
  way does not stop the clean-up of the vault (ON7), and whoever asks meanwhile gets the same answer instead of
  paying for another. It runs outside any transaction.
  """
  require Logger

  alias Tejente.EventBus.Admin
  alias Tejente.Knowledge.Shared.Application.{ProbeAi, ProbeVault}
  alias TejenteWeb.{Composition, Endpoint, Mail}
  alias TejenteWeb.Mail.TestMail
  alias TejenteWeb.Setup.Runner

  @type check :: :database | :vault | :ai | :mail | :url
  @type status :: :ok | :warning | :blocked
  @type result :: %{
          required(:id) => check(),
          required(:status) => status(),
          required(:reason) => atom(),
          optional(:variables) => [String.t()],
          optional(:smtp) => [String.t()],
          optional(:dimensions) => pos_integer(),
          optional(:to) => String.t(),
          optional(:url) => String.t()
        }

  @doc "The checks, in the order of the page."
  @spec ids() :: [check()]
  def ids, do: [:database, :vault, :ai, :mail, :url]

  @doc """
  `email` is where the test mail goes, written in `locale`. `done` gets the results, or `:failed`, even if
  who asked is gone (see `Runner.run/2`).
  """
  @spec run(%{email: String.t() | nil, locale: String.t()}, ([result()] | :failed -> term())) ::
          [result()]
  def run(asker, done \\ fn _ -> :ok end),
    do: Runner.run(fn -> Enum.map(ids(), &check(&1, asker)) end, done)

  @doc "Whether the onboarding may go on: every check is there and none blocks."
  @spec passed?([result()] | term()) :: boolean()
  def passed?([_ | _] = results), do: Enum.all?(results, &(&1.status != :blocked))
  def passed?(_), do: false

  defp check(:database, _asker) do
    case database() do
      :ok -> result(:database, :ok, :ok)
      reason -> result(:database, :blocked, reason)
    end
  end

  defp check(:vault, _asker) do
    probes = Composition.probes()

    case ProbeVault.run(%{vault: probes.vault, report: &log_vault/2}) do
      :ok -> result(:vault, :ok, :ok)
      {:error, reason} -> result(:vault, :blocked, reason, vault_variables(probes.vault))
    end
  end

  defp check(:ai, _asker) do
    answers = ProbeAi.run(%{ai: Composition.probes().ai})

    failures =
      for {model, {:error, reason}} <- [llm: answers.llm, embedding: answers.embedding],
          do: {model, reason}

    blocking = Enum.find(failures, fn {_, reason} -> blocking?(reason) end)

    cond do
      blocking ->
        {model, reason} = blocking
        ai_blocked(model, reason)

      failures != [] ->
        result(:ai, :warning, failures |> hd() |> elem(1))

      answers.embedding == :disabled ->
        result(:ai, :ok, :disabled)

      true ->
        result(:ai, :ok, :ok)
    end
  end

  defp check(:mail, asker) do
    cond do
      not Mail.enabled?() ->
        not_configured()

      sent = Application.get_env(:tejente_web, :setup_test_mail) ->
        mail_sent(sent)

      true ->
        send_test_mail(asker)
    end
  end

  defp check(:url, _asker) do
    url = Endpoint.url()

    checked =
      if String.starts_with?(url, "https://"),
        do: result(:url, :ok, :ok),
        else: result(:url, :warning, :no_https, ["TEJENTE_PUBLIC_URL"])

    Map.put(checked, :url, url)
  end

  # the runner lets one check at a time through, so two cannot both find no mail sent yet
  defp send_test_mail(%{email: email, locale: locale}) do
    message = Mail.in_locale(locale, fn -> TestMail.build(email) end)

    case Mail.deliver(message) do
      :ok ->
        Application.put_env(:tejente_web, :setup_test_mail, email)
        mail_sent(email)

      {:error, _} ->
        mail_failed()
    end
  rescue
    # what a provider says may carry the key (ON8): only its kind is logged
    exception ->
      Logger.warning("the test mail was not sent: #{inspect(exception.__struct__)}")
      mail_failed()
  end

  defp mail_sent(email), do: Map.put(result(:mail, :ok, :sent), :to, email)

  defp mail_failed, do: result(:mail, :warning, :failed, failed_variables())

  # what to look at on the server, of the provider that was tried
  defp failed_variables do
    if Application.get_env(:tejente_web, Mail, [])[:adapter] == Mail.Smtp,
      do:
        Enum.map(~w(HOST PORT USERNAME PASSWORD TLS), &("TEJENTE_SMTP_" <> &1)) ++
          ["TEJENTE_MAIL_FROM"],
      else: ["RESEND_API_KEY", "TEJENTE_MAIL_FROM"]
  end

  # the page sends the person to the log for the detail (ON6)
  defp log_vault(outcome, detail),
    do: Logger.error("the document store failed the system check (#{outcome}): #{detail}")

  defp database do
    {module, function} = Application.get_env(:tejente_web, :setup_database, {Admin, :database})
    apply(module, function, [])
  rescue
    _ -> :unreachable
  catch
    _, _ -> :unreachable
  end

  # a start with a provider stops without a sender and a public address: name those still missing, for each
  # of the two ways, Resend or the own SMTP server
  defp not_configured do
    missing =
      for {key, variable} <- [from: "TEJENTE_MAIL_FROM", public_url: "TEJENTE_PUBLIC_URL"],
          Application.get_env(:tejente_web, Mail, [])[key] in [nil, ""],
          do: variable

    result(:mail, :warning, :not_configured, missing ++ ["RESEND_API_KEY"])
    |> Map.put(:smtp, missing ++ ["TEJENTE_SMTP_HOST"])
  end

  defp blocking?(reason),
    do: reason in [:rejected_key, :no_credit, :unknown_model, :wrong_dimensions]

  # the embedding model is not offered to `config set`: its size is fixed by the first migration
  defp ai_blocked(:embedding, reason) when reason in [:unknown_model, :wrong_dimensions] do
    size = Application.get_env(:tejente_knowledge, :embedding_dimensions)
    Map.put(result(:ai, :blocked, reason), :dimensions, size)
  end

  defp ai_blocked(:llm, :unknown_model),
    do: result(:ai, :blocked, :unknown_model, ["TEJENTE_LLM_MODEL"])

  defp ai_blocked(_, reason), do: result(:ai, :blocked, reason, ["OPENROUTER_API_KEY"])

  defp vault_variables(Tejente.Knowledge.Shared.Infrastructure.S3Vault),
    do: Enum.map(~w(ENDPOINT BUCKET REGION ACCESS_KEY SECRET_KEY), &("TEJENTE_S3_" <> &1))

  # the folder of the disk vault is set by the compose of the installation: there is nothing to set
  defp vault_variables(_), do: []

  defp result(id, status, reason, variables \\ []),
    do: %{id: id, status: status, reason: reason, variables: variables}
end
