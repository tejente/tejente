defmodule Tejente.Knowledge.Shared.Application.Prompts.ClaimQuestions do
  @moduledoc """
  Prompt: the phrasings people use for the claim's fact (ADR-039). Unlike
  `InverseQuestions`, one claim gets several, and they are indexed as aliases when the
  claim is published.
  """
  @behaviour Tejente.Knowledge.Shared.Application.LlmTask

  @max_question 200
  @max_per_claim 3

  @impl true
  def version, do: "claim-questions/1"

  @impl true
  def system,
    do:
      "You write the questions an employee would ask whose answer is the given statement. " <>
        "Up to #{@max_per_claim} per statement: different ways of asking the same thing, with " <>
        "different words, as colleagues actually write them. Keep the meaning: never widen, " <>
        "narrow or negate it. Same language as the statement. Do not copy the statement and " <>
        "do not put the answer in the question."

  @impl true
  def schema do
    %{
      "type" => "object",
      "required" => ["questions"],
      "properties" => %{
        "questions" => %{
          "type" => "array",
          "items" => %{
            "type" => "object",
            "required" => ["id", "question"],
            "properties" => %{
              "id" => %{"type" => "string"},
              "question" => %{"type" => "string", "maxLength" => @max_question}
            }
          }
        }
      }
    }
  end

  @impl true
  def examples do
    [
      %{
        "input" => %{"id" => "claim_1", "text" => "Roofs in zone B use EPDM membranes."},
        "output" => %{
          "id" => "claim_1",
          "question" => "What do we waterproof the roofs with in zone B?"
        }
      }
    ]
  end

  @impl true
  def prompt(%{claims: claims}), do: Enum.map_join(claims, "\n", &"#{&1.id}: #{&1.text}")

  @doc "A map claim id → up to three phrasings, or nil when nothing valid came back."
  @impl true
  def parse(%{"questions" => questions}, %{claims: claims}) when is_list(questions) do
    asked = MapSet.new(claims, & &1.id)

    out =
      Enum.reduce(questions, %{}, fn
        %{"id" => id, "question" => q}, acc when is_binary(id) and is_binary(q) ->
          add(acc, id, asked, String.trim(q))

        _other, acc ->
          acc
      end)

    if map_size(out) > 0, do: out
  end

  def parse(_raw, _input), do: nil

  defp add(acc, id, asked, q) do
    kept = Map.get(acc, id, [])

    if MapSet.member?(asked, id) and q != "" and String.length(q) <= @max_question and
         length(kept) < @max_per_claim and not repeated?(kept, q) do
      Map.put(acc, id, kept ++ [q])
    else
      acc
    end
  end

  defp repeated?(kept, q), do: Enum.any?(kept, &(String.downcase(&1) == String.downcase(q)))

  @impl true
  def input_from_json(%{"claims" => claims}),
    do: %{claims: Enum.map(claims, &%{id: &1["id"], text: &1["text"]})}

  @impl true
  def output_to_json(out), do: out
end
