defmodule TejenteWeb.Setup.CheckReport do
  @moduledoc """
  What a run of the system check says (ON5, ON6): the sentence about the whole and one row per check, with
  what to type on the server. The onboarding (`SetupLive`) and `/admin/system` (WB23) show it alike.
  """
  use TejenteWeb, :html

  alias TejenteWeb.Onboarding
  alias TejenteWeb.Setup.Checks

  @doc "The heading and the rows. `results` is `nil` while there is none and `:failed` when the run died."
  attr :results, :any, required: true
  attr :checking, :boolean, required: true

  def report(assigns) do
    assigns = assign(assigns, :blocking, blocking(assigns.results))

    ~H"""
    <div role="status">
      <h1 class="cj-page-title">{title(@checking, @results, @blocking)}</h1>
      <p class="cj-page-intro">{intro(@checking, @results, @blocking)}</p>
    </div>
    <ul class="cj-checks" aria-label={gettext("System checks")}>
      <Onboarding.check_row
        :for={row <- rows(@results)}
        id={"check-#{row.id}"}
        name={name(row.id)}
        status={row.status}
        commands={commands(row)}
        ways={ways(row)}
      >
        {sentence(row)}
      </Onboarding.check_row>
    </ul>
    <Onboarding.other_ways :if={Enum.any?(rows(@results), &commands?/1)} />
    """
  end

  @doc "How many checks block."
  def blocking(results) when is_list(results),
    do: Enum.count(results, &(&1.status == :blocked))

  def blocking(_), do: 0

  defp rows(results) when is_list(results), do: results
  defp rows(nil), do: Enum.map(Checks.ids(), &%{id: &1, status: :checking, reason: :checking})
  defp rows(:failed), do: []

  defp title(true, _, _), do: gettext("Checking the system")
  defp title(_, :failed, _), do: gettext("The system could not be checked")
  defp title(_, _, 0), do: gettext("All set to start")

  defp title(_, _, 1), do: gettext("One thing to fix")
  defp title(_, _, count), do: gettext("%{count} things to fix", count: count)

  defp intro(true, _, _), do: gettext("This takes a few seconds.")
  defp intro(_, :failed, _), do: gettext("Check again.")

  defp intro(_, _, 0),
    do: gettext("We have tried what Tejente needs to work. A warning does not stop you.")

  defp intro(_, _, _),
    do: gettext("Correct it on the server and check again. You will not lose anything.")

  defp vault_failure(:write_failed), do: gettext("Tejente cannot save files.")
  defp vault_failure(:read_failed), do: gettext("Tejente cannot read back what it saves.")
  defp vault_failure(:mismatch), do: gettext("What Tejente reads back is not what it saved.")
  defp vault_failure(:remove_failed), do: gettext("Tejente cannot remove files.")

  defp name(:database), do: gettext("Database")
  defp name(:vault), do: gettext("Document store")
  defp name(:ai), do: gettext("Artificial intelligence")
  defp name(:mail), do: gettext("Mail")
  defp name(:url), do: gettext("Public address")

  # What to type on the server (ON6). A changed setting is read by the next start, so it ends with one.
  # `tejente config set` refuses what the compose sets itself: no command of it names those.
  defp commands(%{id: :database, reason: :pending_migrations}), do: ["sudo tejente restart"]
  defp commands(%{id: :database, status: :blocked}), do: ["sudo tejente status"]
  defp commands(%{id: :vault, status: :blocked, variables: []}), do: ["sudo tejente logs"]

  # mail that is not configured has two ways, each with its own commands (`ways/1`)
  defp commands(%{smtp: _}), do: []

  defp commands(%{variables: [_ | _] = variables}), do: set_and_restart(variables)

  defp commands(_row), do: []

  defp commands?(row), do: commands(row) != [] or ways(row) != []

  defp ways(%{smtp: smtp, variables: resend}) do
    [
      %{id: "resend", title: gettext("With Resend"), commands: set_and_restart(resend)},
      %{id: "smtp", title: gettext("With your own SMTP server"), commands: set_and_restart(smtp)}
    ]
  end

  defp ways(_row), do: []

  defp set_and_restart(variables),
    do: Enum.map(variables, &("sudo tejente config set " <> &1)) ++ ["sudo tejente restart"]

  defp sentence(%{status: :checking}), do: gettext("Checking…")

  defp sentence(%{id: :database, status: :ok}), do: gettext("Connected and up to date.")

  defp sentence(%{id: :database, reason: :pending_migrations}),
    do:
      gettext(
        "The database is not up to date. Restart Tejente, which updates it; if it stays so, check DATABASE_URL:"
      )

  defp sentence(%{id: :database}),
    do:
      gettext(
        "Tejente cannot use the database. See how its services are on the server; if you run it without the tejente command, check DATABASE_URL:"
      )

  defp sentence(%{id: :vault, status: :ok}), do: gettext("It stores and returns encrypted files.")

  defp sentence(%{id: :vault, reason: reason, variables: []}),
    do:
      vault_failure(reason) <>
        " " <>
        gettext(
          "Check that the disk is not full and that Tejente may write in the document folder (TEJENTE_VAULT_DIR, if you set it yourself). The log has the detail:"
        )

  defp sentence(%{id: :vault, reason: reason, variables: variables}),
    do:
      vault_failure(reason) <>
        " " <>
        gettext("Check %{variables} on the server and restart Tejente:",
          variables: Enum.join(variables, ", ")
        )

  defp sentence(%{id: :ai, reason: :ok}), do: gettext("OpenRouter answers with your key.")

  defp sentence(%{id: :ai, reason: :disabled}),
    do: gettext("This installation uses local models: there is no external service to check.")

  defp sentence(%{id: :ai, reason: :rejected_key}),
    do:
      gettext(
        "OpenRouter rejects the key (OPENROUTER_API_KEY). Change it on the server and restart Tejente:"
      )

  defp sentence(%{id: :ai, reason: :no_credit}),
    do:
      gettext(
        "The OpenRouter account has no credit. Add credit, or set another OPENROUTER_API_KEY and restart Tejente:"
      )

  defp sentence(%{id: :ai, reason: :unknown_model, dimensions: size}),
    do:
      gettext(
        "OpenRouter does not serve the model of TEJENTE_EMBEDDING_MODEL. Put in TEJENTE_EMBEDDING_MODEL, in the server's configuration, a model of %{size} dimensions and restart Tejente.",
        size: size
      )

  defp sentence(%{id: :ai, reason: :unknown_model}),
    do:
      gettext(
        "OpenRouter does not serve the model of TEJENTE_LLM_MODEL. Change it on the server and restart Tejente:"
      )

  defp sentence(%{id: :ai, reason: :wrong_dimensions, dimensions: size}),
    do:
      gettext(
        "The embedding model does not give vectors of %{size} dimensions, the size of this installation (TEJENTE_EMBEDDING_DIMENSIONS). Put in TEJENTE_EMBEDDING_MODEL, in the server's configuration, a model of %{size} dimensions and restart Tejente.",
        size: size
      )

  defp sentence(%{id: :ai, reason: :timeout}),
    do: gettext("OpenRouter took too long to answer. You can continue and check again later.")

  defp sentence(%{id: :ai, reason: :rate_limited}),
    do:
      gettext("OpenRouter is limiting the requests now. You can continue and check again later.")

  defp sentence(%{id: :ai, reason: :provider_error}),
    do: gettext("OpenRouter has a failure now. You can continue and check again later.")

  defp sentence(%{id: :ai, reason: :unreachable}),
    do:
      gettext(
        "OpenRouter cannot be reached. Check that the server has access to the internet; you can continue."
      )

  defp sentence(%{id: :ai}),
    do:
      gettext("OpenRouter answered in an unexpected way. You can continue and check again later.")

  defp sentence(%{id: :mail, reason: :sent, to: email}),
    do:
      gettext(
        "A test mail was sent to %{email}. Look at its inbox: that the provider accepted it does not mean it arrived.",
        email: email
      )

  defp sentence(%{id: :mail, reason: :failed, variables: variables}),
    do:
      gettext(
        "Mail does not work: the test mail was not accepted, so invitations and codes will not arrive. Check %{variables} on the server and restart Tejente:",
        variables: Enum.join(variables, ", ")
      )

  defp sentence(%{id: :mail, variables: variables, smtp: smtp}),
    do:
      gettext(
        "Not configured. Invitations are copied by hand. Claude and ChatGPT need it to connect. To configure it, set %{resend} (with Resend) or %{smtp} (with your own SMTP server) before restarting Tejente:",
        resend: Enum.join(variables, ", "),
        smtp: Enum.join(smtp, ", ")
      )

  defp sentence(%{id: :url, status: :ok, url: url}),
    do: gettext("%{url}, with a secure connection.", url: url)

  defp sentence(%{id: :url, url: url}),
    do:
      gettext(
        "%{url}, without a secure connection. Set TEJENTE_PUBLIC_URL to an https address and restart Tejente:",
        url: url
      )
end
