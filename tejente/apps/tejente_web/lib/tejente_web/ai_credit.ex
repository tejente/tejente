defmodule TejenteWeb.AiCredit do
  @moduledoc """
  OR19–OR21: where an AI credit stands, for the three screens that say it. `networks` has the credit and `knowledge`
  what was spent of it, counted as the stop counts it (AIK9); neither knows the other, so they are joined here, the
  one place that works out the state. What cannot be read is told as unknown: never an amount that was not read.
  Who calls it asks `networks` for the credit first, so a network without one reads no spend.
  """
  use Gettext, backend: TejenteWeb.Gettext

  require Logger

  alias Tejente.Knowledge.Shared.Application.AiCosts
  alias TejenteWeb.Costs

  @typedoc """
  `state` is what holds now and `without_key` what would hold with no key of its own. `spent` and `left` are
  `:unknown` when they cannot be read; `left` is never below zero.
  """
  @type view :: %{
          credit_usd: Decimal.t(),
          spent: Decimal.t() | :unknown,
          left: Decimal.t() | :unknown,
          state: :in_use | :own_key | :spent | :capped | :unknown,
          without_key: :in_use | :spent | :capped | :unknown
        }

  @type terms :: %{
          credit_usd: Decimal.t(),
          granted_at: DateTime.t(),
          monthly_cap_usd: Decimal.t()
        }

  @doc "The credit of one network."
  @spec of(String.t(), terms(), boolean()) :: view()
  def of(network, terms, own_key?) do
    spent = read(fn -> AiCosts.credit_spent(network, terms.granted_at) end)
    view(terms, spent, month_spent(), own_key?)
  end

  @doc """
  The credits of several networks, `%{network_id => {terms, own_key?}}`, with one query for what they spent and
  none when there is no credit (OR21).
  """
  @spec all(%{String.t() => {terms(), boolean()}}) :: %{String.t() => view()}
  def all(credits) when map_size(credits) == 0, do: %{}

  def all(credits) do
    grants = Map.new(credits, fn {network, {terms, _}} -> {network, terms.granted_at} end)
    spent = read(fn -> AiCosts.credits_spent(grants) end)
    month = month_spent()

    Map.new(credits, fn {network, {terms, own_key?}} ->
      {network, view(terms, of_network(spent, network), month, own_key?)}
    end)
  end

  @doc "A spend in USD with two decimals; one above zero and below a cent is told as such."
  @spec amount(Decimal.t() | :unknown) :: String.t()
  def amount(:unknown), do: gettext("cannot be read now")

  def amount(%Decimal{} = value) do
    cent = Decimal.new("0.01")

    if Decimal.compare(value, 0) == :gt and Decimal.compare(value, cent) == :lt,
      do: gettext("less than %{amount}", amount: Costs.money(cent)),
      else: Costs.money(value)
  end

  defp view(terms, spent, month_spent, own_key?) do
    facts = %{
      own_key?: false,
      credit_usd: terms.credit_usd,
      spent: spent,
      monthly_cap_usd: terms.monthly_cap_usd,
      month_spent: month_spent
    }

    %{
      credit_usd: terms.credit_usd,
      spent: spent,
      left: left(terms.credit_usd, spent),
      state: AiCosts.credit_state(%{facts | own_key?: own_key?}),
      without_key: AiCosts.credit_state(facts)
    }
  end

  defp left(_credit, :unknown), do: :unknown
  defp left(credit, spent), do: Decimal.max(Decimal.sub(credit, spent), Decimal.new(0))

  defp of_network(:unknown, _network), do: :unknown
  defp of_network(spent, network), do: Map.fetch!(spent, network)

  defp month_spent, do: read(fn -> AiCosts.credit_month_spent(AiCosts.credit_month()) end)

  defp read(fun) do
    fun.()
  rescue
    error -> unread(error.__struct__)
  catch
    kind, _ -> unread(kind)
  end

  defp unread(what) do
    Logger.warning("the spend of an AI credit was not read: #{inspect(what)}")
    :unknown
  end
end
