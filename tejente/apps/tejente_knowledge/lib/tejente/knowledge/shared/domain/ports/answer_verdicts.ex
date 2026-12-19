defmodule Tejente.Knowledge.Shared.Domain.Ports.AnswerVerdicts do
  @moduledoc """
  The verdicts of the answer judge, kept so the same judgement is not paid twice (GP11). A verdict
  belongs to a question (its hash), a claim, a claim version and a model: a new version of the claim
  or another model asks again. Only the score and the confidence are kept: the model gives no text.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type verdict :: %{score: float(), confidence: float()}

  @callback get(
              Scope.t(),
              question_hash :: String.t(),
              claim_id :: String.t(),
              version :: pos_integer(),
              model :: String.t()
            ) :: verdict() | nil

  @callback save(
              Scope.t(),
              question_hash :: String.t(),
              claim_id :: String.t(),
              version :: pos_integer(),
              model :: String.t(),
              verdict()
            ) :: :ok
end
