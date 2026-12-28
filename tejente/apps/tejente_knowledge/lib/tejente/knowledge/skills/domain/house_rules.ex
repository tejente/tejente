defmodule Tejente.Knowledge.Skills.Domain.HouseRules do
  @moduledoc """
  What the house rules of a network may carry (SS15, ADR-085): they reach every agent, so they are short,
  plain text that a person can read whole (no invisible characters) and hold no secret. The forbidden data of the areas is checked by the use case. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max 8000

  # what looks like a credential itself, not a sentence about credentials
  @secrets [
    ~r/-----BEGIN [A-Z ]*PRIVATE KEY-----/,
    # our own API keys
    ~r/\bak_[a-z2-7]{8}_[A-Za-z0-9_-]{20,}/,
    ~r/\bAKIA[0-9A-Z]{16}\b/,
    ~r/\bgh[pousr]_[A-Za-z0-9]{20,}/,
    ~r/\bsk-[A-Za-z0-9_-]{20,}/,
    ~r/\bxox[abprs]-[A-Za-z0-9-]{10,}/,
    ~r/\bAIza[0-9A-Za-z_-]{30,}/,
    ~r/\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/,
    ~r/\bBearer\s+[A-Za-z0-9._~+\/-]{20,}/i,
    # a user and password inside an address
    ~r{\b[a-z][a-z0-9+.-]*://[^\s/:@]+:[^\s/@]+@}i,
    ~r/\b(password|passwd|pwd|contraseña|clave|secret|token|api[_ -]?key)\b\s*[:=]\s*\S{6,}/iu
  ]

  # NUL and the other controls of C0 and C1; tab, new line and carriage return are text
  @control ~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x{9F}]/u

  # characters nobody sees that an agent reads: zero width, joiners and fillers, bidi marks, overrides and
  # isolates, deprecated format characters, line and paragraph separators, interlinear and musical controls,
  # variation selectors (all but U+FE0F, which ordinary emoji carry) and the tag block
  @invisible ~r/[\x{00AD}\x{034F}\x{061C}\x{115F}\x{1160}\x{180E}\x{200B}-\x{200F}\x{2028}-\x{202E}\x{2060}-\x{206F}\x{3164}\x{FE00}-\x{FE0E}\x{FEFF}\x{FFA0}\x{FFF9}-\x{FFFB}\x{1D173}-\x{1D17A}\x{E0000}-\x{E007F}\x{E0100}-\x{E01EF}]/u

  @doc "The characters nobody sees that an agent reads."
  @spec invisible() :: Regex.t()
  def invisible, do: @invisible

  @spec max_length() :: pos_integer()
  def max_length, do: @max

  @spec check(term()) :: :ok | {:error, DomainError.t()}
  def check(rules) do
    cond do
      not is_binary(rules) or not String.valid?(rules) ->
        invalid("houseRules is a text")

      String.length(rules) > @max ->
        invalid("houseRules has at most #{@max} characters")

      # a NUL is dropped when stored, which would break the hash of the version
      String.match?(rules, @control) ->
        invalid("houseRules has control characters: send plain text")

      String.match?(rules, @invisible) ->
        invalid(
          "houseRules has invisible characters, which can hide instructions: send plain text"
        )

      Enum.any?(@secrets, &Regex.match?(&1, rules)) ->
        {:error,
         DomainError.new(
           :secret_detected,
           "houseRules carries what looks like a secret. They reach every agent: take it out"
         )}

      true ->
        :ok
    end
  end

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
