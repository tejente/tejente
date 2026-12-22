defmodule TejenteWeb.Setup.Checks do
  @moduledoc """
  ON5, ON6: what the system check of the onboarding asks, in the order the page shows it: database and
  migrations, vault, AI, mail and public address. The database, the vault and the AI are real calls; mail and
  address are read from the configuration. Only what prevents working blocks. A result carries no text of a
  provider and no setting but the public address.

  `run/0` probes in a task of its own, not linked to who asks, so a page that is closed half way does not stop
  the clean-up of the vault (ON7). It runs outside any transaction.
  """
  alias Tejente.EventBus.Admin
  alias Tejente.Knowledge.Shared.Application.{ProbeAi, ProbeVault}
  alias TejenteWeb.{Composition, Endpoint, Mail}

  @type check :: :database | :vault | :ai | :mail | :url
  @type status :: :ok | :warning | :blocked
  @type result :: %{
          required(:id) => check(),
          required(:status) => status(),
          required(:reason) => atom(),
          optional(:variable) => String.t(),
          optional(:url) => String.t()
        }

  @doc "The checks, in the order of the page."
  @spec ids() :: [check()]
  def ids, do: [:database, :vault, :ai, :mail, :url]

  @spec run() :: [result()]
  def run do
    TejenteWeb.SetupTasks
    |> Task.Supervisor.async_nolink(fn -> Enum.map(ids(), &check/1) end)
    |> Task.await(:infinity)
  end

  @doc "Whether the onboarding may go on: every check is there and none blocks."
  @spec passed?([result()] | term()) :: boolean()
  def passed?([_ | _] = results), do: Enum.all?(results, &(&1.status != :blocked))
  def passed?(_), do: false

  defp check(:database) do
    case database() do
      :ok -> result(:database, :ok, :ok)
      reason -> result(:database, :blocked, reason, "DATABASE_URL")
    end
  end

  defp check(:vault) do
    probes = Composition.probes()

    case ProbeVault.run(%{vault: probes.vault}) do
      :ok -> result(:vault, :ok, :ok)
      {:error, reason} -> result(:vault, :blocked, reason, vault_variable(probes.vault))
    end
  end

  defp check(:ai) do
    answers = ProbeAi.run(%{ai: Composition.probes().ai})

    failures =
      for {model, {:error, reason}} <- [llm: answers.llm, embedding: answers.embedding],
          do: {model, reason}

    blocking = Enum.find(failures, fn {_, reason} -> blocking?(reason) end)

    cond do
      blocking ->
        {model, reason} = blocking
        result(:ai, :blocked, reason, ai_variable(model, reason))

      failures != [] ->
        result(:ai, :warning, failures |> hd() |> elem(1))

      answers.embedding == :disabled ->
        result(:ai, :ok, :disabled)

      true ->
        result(:ai, :ok, :ok)
    end
  end

  defp check(:mail) do
    if Mail.enabled?(),
      do: result(:mail, :ok, :ok),
      else: result(:mail, :warning, :not_configured, "RESEND_API_KEY")
  end

  defp check(:url) do
    url = Endpoint.url()

    checked =
      if String.starts_with?(url, "https://"),
        do: result(:url, :ok, :ok),
        else: result(:url, :warning, :no_https, "TEJENTE_PUBLIC_URL")

    Map.put(checked, :url, url)
  end

  defp database do
    {module, function} = Application.get_env(:tejente_web, :setup_database, {Admin, :database})
    apply(module, function, [])
  rescue
    _ -> :unreachable
  catch
    _, _ -> :unreachable
  end

  defp blocking?(reason), do: reason in [:rejected_key, :no_credit, :unknown_model]

  defp ai_variable(:llm, :unknown_model), do: "TEJENTE_LLM_MODEL"
  defp ai_variable(:embedding, :unknown_model), do: "TEJENTE_EMBEDDING_MODEL"
  defp ai_variable(_, _), do: "OPENROUTER_API_KEY"

  defp vault_variable(Tejente.Knowledge.Shared.Infrastructure.S3Vault),
    do: "TEJENTE_S3_ENDPOINT"

  defp vault_variable(_), do: "TEJENTE_VAULT_DIR"

  defp result(id, status, reason, variable \\ nil) do
    base = %{id: id, status: status, reason: reason}
    if variable, do: Map.put(base, :variable, variable), else: base
  end
end
