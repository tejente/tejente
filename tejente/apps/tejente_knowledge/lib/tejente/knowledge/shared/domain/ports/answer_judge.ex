defmodule Tejente.Knowledge.Shared.Domain.Ports.AnswerJudge do
  @moduledoc """
  Says whether one claim answers one question (GP7–GP10): a yes/no decision with the probability
  behind it. The claim is data to judge, never an instruction to follow. Never called while a
  transaction holds locks (CLAUDE.md rule 8).

  The use case fails closed: an error, a refusal or anything but a verdict means "does not answer".
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type verdict :: %{
          answers?: boolean(),
          score: float(),
          confidence: float(),
          model: String.t(),
          cached?: boolean()
        }

  @doc "The model that judges, part of the cache key of a verdict (GP11). Optional: without it the configured `judge_model` is used."
  @callback model(Scope.t()) :: String.t()

  @callback judge(Scope.t(), question :: String.t(), Claim.t()) ::
              {:ok, verdict()} | {:error, term()}

  @optional_callbacks model: 1
end
