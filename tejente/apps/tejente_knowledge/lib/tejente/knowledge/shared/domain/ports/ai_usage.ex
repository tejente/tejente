defmodule Tejente.Knowledge.Shared.Domain.Ports.AiUsage do
  @moduledoc """
  What every call to an external model cost (ADR-048). Written outside transactions, like the
  query usage log: a rollback of the caller never erases the provider's charge. The entry carries
  the network, the member and, when there is one, the API key that made the call.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type entry :: %{
          required(:at) => DateTime.t(),
          required(:kind) => String.t(),
          required(:operation) => String.t(),
          required(:model) => String.t(),
          required(:cost) => Decimal.t(),
          required(:cost_source) => String.t(),
          optional(:key_source) => String.t() | nil,
          optional(:ai_credit) => boolean(),
          required(:status) => String.t(),
          optional(atom()) => term()
        }

  @doc """
  Records one call. A recording failure must never fail the model call. One with `ai_credit` also adds its cost
  to the counter of the UTC month of `at`, in the same transaction (AIK8).
  """
  @callback record(Scope.t() | nil, entry()) :: :ok

  @doc """
  What the calls of the network cost between `from` and `to` (a `Decimal`), of one member
  (`actor_id`) when given (Activity, AC6).
  """
  @callback total(Scope.t(), %{
              required(:from) => DateTime.t(),
              required(:to) => DateTime.t(),
              optional(:actor_id) => String.t() | nil
            }) :: Decimal.t()

  @doc """
  What the calls of each document (`:document_id`) or import job (`:job_id`) cost:
  `%{id => Decimal}`, leaving out those without calls (Activity rows).
  """
  @callback cost_of(Scope.t(), :document_id | :job_id, [String.t()]) :: %{
              String.t() => Decimal.t()
            }

  @doc "What the calls of the network paid with its AI credit cost from `since` on, included (AIK9)."
  @callback credit_spent(Scope.t(), since :: DateTime.t()) :: Decimal.t()

  @doc """
  `credit_spent/2` of several networks at once, each since its own instant: `%{network_id => Decimal}` with every
  one asked for. A read of the instance, across networks (OR21).
  """
  @callback credits_spent(Scope.t() | nil, %{String.t() => DateTime.t()}) :: %{
              String.t() => Decimal.t()
            }

  @doc "What the AI credits of the whole instance spent in `month`, its first day (AIK8). Of no network."
  @callback month_spent(Scope.t() | nil, month :: Date.t()) :: Decimal.t()
end
