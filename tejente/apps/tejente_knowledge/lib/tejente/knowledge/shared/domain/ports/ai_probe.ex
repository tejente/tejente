defmodule Tejente.Knowledge.Shared.Domain.Ports.AiProbe do
  @moduledoc """
  ON5, ON6: one minimal real call to a model of the installation, to know whether it answers. No retries and
  a short timeout: the person waiting can ask again.
  """

  alias Tejente.Knowledge.Shared.Domain.Scope

  @type model :: :llm | :embedding

  @typedoc "Why a model did not answer; never a text of the provider."
  @type reason ::
          :rejected_key
          | :no_credit
          | :unknown_model
          | :wrong_dimensions
          | :rate_limited
          | :timeout
          | :provider_error
          | :unreachable
          | :failed

  @typedoc "What was asked when the test of a key failed: the key itself or a model."
  @type step :: :key | model() | :judge

  @doc """
  AIK2: whether `secret`, a key of the network of the scope, is valid, is not a management key and can use
  `models`, in that order and once each. Metered in that network.
  """
  @callback check_key(Scope.t(), secret :: (-> String.t()), models :: [step()]) ::
              :ok | {:error, {step(), reason() | :management_key | :refused | :disabled}}

  @doc "`:disabled` when the installation calls no external model of that kind."
  @callback probe(model()) :: :ok | :disabled | {:error, reason()}
end
