defmodule Tejente.EventBus.Config do
  @moduledoc """
  Runtime configuration of one outbox. Options (in the context's config, under
  the outbox module): `subscribers`, `batch_size` (50), `poll_interval_ms`
  (5_000), `max_attempts` (10), `backoff_base_ms` (1_000), `backoff_max_ms`
  (3_600_000), `lock_timeout_s` (60), `prune_after_s` (7 days: `done`/`discarded`
  deliveries), `retain_events_s` (30 days; `nil` keeps events forever), `prune_batch`
  (1_000 rows per Reaper tick), `clock`.
  """
  require Logger

  @enforce_keys [:outbox, :otp_app, :repo, :prefix]
  defstruct [
    :outbox,
    :otp_app,
    :repo,
    :prefix,
    subscribers: [],
    batch_size: 50,
    poll_interval_ms: 5_000,
    max_attempts: 10,
    backoff_base_ms: 1_000,
    backoff_max_ms: 3_600_000,
    lock_timeout_s: 60,
    prune_after_s: 7 * 24 * 3600,
    retain_events_s: 30 * 24 * 3600,
    prune_batch: 1_000,
    clock: Tejente.Shared.Clock
  ]

  @type t :: %__MODULE__{}

  @prefix ~r/\A[a-z_][a-z0-9_]*\z/

  @spec build(module(), atom(), module(), String.t()) :: t()
  def build(outbox, otp_app, repo, prefix) do
    unless Regex.match?(@prefix, prefix),
      do: raise(ArgumentError, "invalid outbox prefix #{inspect(prefix)}")

    opts = Application.get_env(otp_app, outbox, [])

    config =
      struct!(
        __MODULE__,
        Keyword.merge(opts, outbox: outbox, otp_app: otp_app, repo: repo, prefix: prefix)
      )

    validate_unique_names!(config)
    config
  end

  @doc "Notification channel of the outbox."
  def channel(%__MODULE__{prefix: prefix}), do: "#{prefix}_domain_events"

  @doc """
  Subscribers whose module is loadable. A context app tested on its own does
  not have the code of subscribers living in other apps; they are skipped.
  """
  @spec available_subscribers(t()) :: [module()]
  def available_subscribers(%__MODULE__{subscribers: subscribers}) do
    Enum.filter(subscribers, fn module ->
      available? = Code.ensure_loaded?(module) and function_exported?(module, :handle, 1)

      unless available?,
        do: Logger.debug("event_bus: subscriber #{inspect(module)} not available, skipped")

      available?
    end)
  end

  @doc "Names of the available subscribers interested in `event_module`."
  @spec subscribers_for(t(), module()) :: [String.t()]
  def subscribers_for(config, event_module) do
    for s <- available_subscribers(config), event_module in s.subscribed_to(), do: s.name()
  end

  defp validate_unique_names!(%__MODULE__{} = config) do
    names = config |> available_subscribers() |> Enum.map(& &1.name())
    duplicated = names -- Enum.uniq(names)

    if duplicated != [],
      do:
        raise(
          ArgumentError,
          "duplicated subscriber names in #{inspect(config.outbox)}: #{inspect(duplicated)}"
        )
  end
end
