defmodule Tejente.Knowledge.Shared.Domain.ForbiddenPatterns do
  @moduledoc """
  Forbidden data by pattern. A rule is a known name
  (`email`, `phone`, `national_id`) or a `/regular expression/`. An unknown
  name is an error, so a typo never leaves data unprotected.
  """

  @known %{
    "email" => ~S"[\p{L}\p{N}._%+-]+@[\p{L}\p{N}-]+(\.[\p{L}\p{N}-]+)+",
    "phone" => ~S"\+?\d(?:[ .-]?\d){8,}",
    # Spanish DNI and NIE
    "national_id" => ~S"\b(?:\d{8}|[XYZ]\d{7})[- ]?[A-Za-z]\b"
  }

  @spec pattern_for(String.t()) :: {:ok, Regex.t()} | {:error, String.t()}
  def pattern_for(rule) do
    case {Regex.run(~r{^/(.+)/$}, rule), Map.fetch(@known, rule)} do
      {[_, source], _} -> compile(source, rule)
      {nil, {:ok, source}} -> compile(source, rule)
      {nil, :error} -> {:error, unknown(rule)}
    end
  end

  @doc "Every match of every rule in `text`."
  @spec detect(String.t(), [String.t()]) :: [%{rule: String.t(), match: String.t()}]
  def detect(text, rules) do
    Enum.flat_map(rules, fn rule ->
      {:ok, pattern} = pattern_for(rule)
      pattern |> Regex.scan(text) |> Enum.map(fn [match | _] -> %{rule: rule, match: match} end)
    end)
  end

  defp compile(source, rule) do
    case Regex.compile(source, "iu") do
      {:ok, regex} -> {:ok, regex}
      {:error, _} -> {:error, "Forbidden data rule #{inspect(rule)} is not a valid pattern"}
    end
  end

  defp unknown(rule),
    do:
      ~s(Unknown forbidden data rule "#{rule}": use #{@known |> Map.keys() |> Enum.sort() |> Enum.join(", ")} or /a pattern/)
end
