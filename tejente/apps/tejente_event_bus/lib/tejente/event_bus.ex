defmodule Tejente.EventBus do
  @moduledoc """
  Transactional outbox on Postgres with OTP consumers (no external broker).

    * `Tejente.EventBus.Outbox` — `use` it in a context to get its `Tejente.Shared.EventBus` adapter
      and the supervisor of its consumers.
    * `Tejente.EventBus.Migration` — tables `<prefix>.domain_events` and `<prefix>.event_deliveries`.
    * `Tejente.EventBus.Transaction` — `Tejente.Shared.Transaction` adapter over the same repo.
    * `Tejente.EventBus.Admin` — stats, dead deliveries and manual retry.
    * `Tejente.EventBus.InMemory` — adapter for unit tests.

  Delivery is at-least-once per subscriber; subscribers must be idempotent.
  """
  use Boundary, deps: [Tejente.Shared], exports: :all

  alias Tejente.EventBus.Delivery

  @doc """
  Synchronously delivers every due delivery of `outbox` (optionally only for
  `subscriber: name`). Used by tests and `mix event_bus.consume`.
  Returns `%{done: n, failed: n}`.
  """
  @spec drain(module(), keyword()) :: %{done: non_neg_integer(), failed: non_neg_integer()}
  def drain(outbox, opts \\ []) do
    config = outbox.config()

    config
    |> Tejente.EventBus.Config.available_subscribers()
    |> Enum.filter(&(opts[:subscriber] in [nil, &1.name()]))
    |> Enum.reduce(%{done: 0, failed: 0}, fn subscriber, acc ->
      merge(acc, Delivery.drain_subscriber(config, subscriber))
    end)
  end

  defp merge(a, b), do: %{done: a.done + b.done, failed: a.failed + b.failed}
end
