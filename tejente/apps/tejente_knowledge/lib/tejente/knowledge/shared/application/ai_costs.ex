defmodule Tejente.Knowledge.Shared.Application.AiCosts do
  @moduledoc """
  The two AI cost reports (ADR-048). `report/2` is the instance view: every network, across the
  network boundary, so it needs `knowledge.ai_cost.read` (the instance admin). `report_network/3`
  is a network's own view: the caller also needs the membership admin flag, checked at the delivery
  edge; the query itself is confined to the scope and RLS is the second barrier.

  Ranges are calendar ranges in the reporting time zone (`Europe/Madrid` by default). The budget's
  month is always the current one, whatever range the screen asks for.
  """
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Shared.Domain.{AiCredit, Scope}
  alias Tejente.Shared.Authorization

  @p_instance Permissions.fetch!("knowledge.ai_cost.read")
  @p_network Permissions.fetch!("knowledge.ai_cost.read_network")

  @doc "The instance report (all networks) for `actor`."
  @spec report(map() | nil, map()) :: {:ok, map()} | {:error, term()}
  def report(actor, filters \\ %{}) do
    with :ok <- Authorization.authorize(actor, @p_instance) do
      {:ok, repo().report(window(filters))}
    end
  end

  @doc "One network's report (its members and keys) for `actor`."
  @spec report_network(map() | nil, map(), map()) :: {:ok, map()} | {:error, term()}
  def report_network(actor, scope, filters \\ %{}) do
    with :ok <- Authorization.authorize(actor, @p_network) do
      {:ok, repo().report_network(scope, window(filters))}
    end
  end

  @doc """
  What the calls of one document (optionally one `version`) or one `area` cost (AI8): total and
  split by kind and operation. A network admin's read.
  """
  @spec document_cost(map() | nil, map(), map()) :: {:ok, map()} | {:error, term()}
  def document_cost(actor, scope, filter) do
    with :ok <- Authorization.authorize(actor, @p_network) do
      {:ok, repo().document_cost(scope, filter)}
    end
  end

  @doc """
  What the AI credits of the whole instance spent in the UTC month that starts on `month` (AIK8): an amount of no
  network, for the monthly cap. Whoever calls says who may see it.
  """
  @spec credit_month_spent(Date.t()) :: Decimal.t()
  def credit_month_spent(month), do: repo().month_spent(nil, month)

  @doc """
  What `network` spent with a credit granted at `granted_at`, read as the stop reads it (AIK9). Whoever calls says
  who may see it (OR19).
  """
  @spec credit_spent(String.t(), DateTime.t()) :: Decimal.t()
  def credit_spent(network, granted_at),
    do: repo().credit_spent(Scope.new(network), AiCredit.since(granted_at))

  @doc "`credit_spent/2` of several networks in one query: `%{network_id => granted_at}` in (OR21)."
  @spec credits_spent(%{String.t() => DateTime.t()}) :: %{String.t() => Decimal.t()}
  def credits_spent(grants) do
    repo().credits_spent(
      nil,
      Map.new(grants, fn {network, at} -> {network, AiCredit.since(at)} end)
    )
  end

  @doc "The UTC month the cap of the instance counts now (AIK8)."
  @spec credit_month() :: Date.t()
  def credit_month, do: AiCredit.month(clock().utc_now())

  @doc "Where a credit stands (AIK9): the rule of the stop, for the screens."
  @spec credit_state(AiCredit.facts()) :: AiCredit.state()
  defdelegate credit_state(facts), to: AiCredit, as: :state

  @doc "What each of the given import jobs cost: `%{job_id => %{cost, calls, by_kind}}` (AI9)."
  @spec job_costs(map(), [String.t()]) :: map()
  def job_costs(scope, job_ids), do: repo().job_costs(scope, job_ids)

  @doc "The window of a range: `from`/`to` of the screen, and the current month for the budget."
  @spec window(map()) :: map()
  def window(filters) do
    now = filters[:now] || clock().utc_now()
    tz = Application.get_env(:tejente_knowledge, :report_time_zone, "Europe/Madrid")
    local = DateTime.shift_zone!(now, tz)
    date = DateTime.to_date(local)
    from = start_of(filters[:range] || :month, date)

    %{
      from: utc_midnight(from, tz),
      to: now,
      month_from: utc_midnight(Date.beginning_of_month(date), tz),
      month_to: utc_midnight(Date.add(Date.end_of_month(date), 1), tz),
      timezone: tz,
      model: blank(filters[:model])
    }
  end

  defp start_of(:today, date), do: date
  defp start_of(:week, date), do: Date.beginning_of_week(date)
  defp start_of(:days30, date), do: Date.add(date, -29)
  defp start_of(_, date), do: Date.beginning_of_month(date)

  defp utc_midnight(date, tz) do
    {:ok, local} = DateTime.new(date, ~T[00:00:00], tz)
    DateTime.shift_zone!(local, "Etc/UTC")
  end

  defp blank(nil), do: nil
  defp blank(""), do: nil
  defp blank(value), do: value

  defp clock, do: Application.get_env(:tejente_knowledge, :report_clock, Tejente.Shared.Clock)

  defp repo, do: Application.fetch_env!(:tejente_knowledge, :ai_costs_repository)
end
