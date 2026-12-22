defmodule Tejente.Knowledge.Shared.Domain.Ports.AiProbe do
  @moduledoc """
  ON5, ON6: one minimal real call to a model of the installation, to know whether it answers. No retries and
  a short timeout: the person waiting can ask again.
  """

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

  @doc "`:disabled` when the installation calls no external model of that kind."
  @callback probe(model()) :: :ok | :disabled | {:error, reason()}
end
