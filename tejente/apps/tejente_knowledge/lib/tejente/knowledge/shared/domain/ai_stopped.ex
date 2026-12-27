defmodule Tejente.Knowledge.Shared.Domain.AiStopped do
  @moduledoc """
  AIK10: the reasons why the AI of a network is stopped until somebody does something, or until later: its own key
  fails or is missing (AIK4, AIK6), its credit or the month of the instance is spent, or neither can be read
  (AIK9). Unlike any other failure of a model, whoever asked is told, and what waits for it keeps waiting. The
  messages carry no amounts: not every reader may see them.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @type code ::
          :network_ai_key
          | :network_ai_key_missing
          | :ai_credit_exhausted
          | :instance_ai_credit_exhausted
          | :ai_credit_unavailable

  @own_key "The administrators of the network can add their own OpenRouter key in its settings (AI)."

  @messages %{
    network_ai_key:
      "The network's own OpenRouter key does not work, so its AI is stopped. " <>
        "The administrators of the network can check it in its settings (AI).",
    network_ai_key_missing:
      "The network is not fully set up: it needs its own OpenRouter key for its AI to work. " <>
        "The administrators of the network can add it in its settings (AI).",
    ai_credit_exhausted:
      "The AI credit of this network is spent, so its AI is stopped. " <> @own_key,
    instance_ai_credit_exhausted:
      "The monthly AI limit of the instance has been reached, so the AI of this network is stopped. " <>
        @own_key,
    ai_credit_unavailable:
      "The AI credit of this network cannot be checked now, so nothing was sent. Try again later."
  }

  @doc "Whether `reason`, what a model adapter answered or the code of a `DomainError`, stops the AI."
  @spec code?(term()) :: boolean()
  def code?(reason), do: is_map_key(@messages, reason)

  @doc "The error whoever asked is answered."
  @spec error(code()) :: DomainError.t()
  def error(code), do: DomainError.new(code, Map.fetch!(@messages, code))
end
