defmodule Tejente.Networks.Networks.Domain.Expiry do
  @moduledoc """
  When a network born from open registration ends (OR12–OR14). Its administrators are told 7 days before and 1 day
  before, once each for a date, and nothing is deleted until a day has passed since the last notice. Another date
  starts again.
  """

  @day 86_400
  @week 7 * @day
  # how far a date may be put
  @furthest 3650 * @day

  @enforce_keys [:network_id, :expires_at, :set_at]
  defstruct [:network_id, :expires_at, :set_at, :week_notice_at, :day_notice_at, :failed_at]

  @type notice :: :week | :day
  @type t :: %__MODULE__{
          network_id: String.t(),
          expires_at: DateTime.t(),
          set_at: DateTime.t(),
          week_notice_at: DateTime.t() | nil,
          day_notice_at: DateTime.t() | nil,
          # the last notice did not go out
          failed_at: DateTime.t() | nil
        }

  @doc "The date of a network that is born `now` with a life of `days`."
  @spec after_days(String.t(), pos_integer(), DateTime.t()) :: t()
  def after_days(network_id, days, now),
    do: %__MODULE__{
      network_id: network_id,
      expires_at: DateTime.add(now, days * @day),
      set_at: now
    }

  @doc "The date the instance gives it: to come, and within ten years."
  @spec on(String.t(), DateTime.t(), DateTime.t()) ::
          {:ok, t()} | {:error, {:invalid, module(), :expires_at}}
  def on(network_id, %DateTime{} = date, now) do
    if DateTime.after?(date, now) and not DateTime.after?(date, DateTime.add(now, @furthest)),
      do: {:ok, %__MODULE__{network_id: network_id, expires_at: date, set_at: now}},
      else: {:error, {:invalid, __MODULE__, :expires_at}}
  end

  def on(_network_id, _date, _now), do: {:error, {:invalid, __MODULE__, :expires_at}}

  @doc "What is to be done `now`."
  @spec step(t(), DateTime.t()) :: :wait | {:notify, notice()} | :delete
  def step(%__MODULE__{day_notice_at: %DateTime{}} = expiry, now),
    do: if(DateTime.before?(now, ends_at(expiry, now)), do: :wait, else: :delete)

  def step(%__MODULE__{} = expiry, now) do
    cond do
      reached?(expiry, @day, now) ->
        {:notify, :day}

      is_nil(expiry.week_notice_at) and week_fits?(expiry) and reached?(expiry, @week, now) ->
        {:notify, :week}

      true ->
        :wait
    end
  end

  # a life shorter than the notice does not get it
  defp week_fits?(expiry),
    do: not DateTime.after?(expiry.set_at, DateTime.add(expiry.expires_at, -@week))

  defp reached?(expiry, before, now),
    do: not DateTime.before?(now, DateTime.add(expiry.expires_at, -before))

  @doc "When it is really deleted: its date, or a day after the last notice when that one was late."
  @spec ends_at(t(), DateTime.t()) :: DateTime.t()
  def ends_at(%__MODULE__{} = expiry, now) do
    noticed =
      expiry.day_notice_at || Enum.max([now, DateTime.add(expiry.expires_at, -@day)], DateTime)

    Enum.max([expiry.expires_at, DateTime.add(noticed, @day)], DateTime)
  end

  @spec notified(t(), notice(), DateTime.t()) :: t()
  def notified(expiry, :week, now), do: %{expiry | week_notice_at: now, failed_at: nil}
  def notified(expiry, :day, now), do: %{expiry | day_notice_at: now, failed_at: nil}

  @spec not_notified(t(), DateTime.t()) :: t()
  def not_notified(expiry, now), do: %{expiry | failed_at: now}

  @doc "Whether the screens of its administrators say it: the last 7 days."
  @spec near?(t(), DateTime.t()) :: boolean()
  def near?(expiry, now), do: reached?(expiry, @week, now)

  @doc "Whether it waits for a notice that does not go out."
  @spec waiting?(t()) :: boolean()
  def waiting?(expiry), do: expiry.failed_at != nil
end
