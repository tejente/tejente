defmodule Tejente.Knowledge.Shared.Application.Prompts.InverseQuestions do
  @moduledoc "Prompt: turn claims into the natural question each one answers (explore/answerable, ADR-014)."
  @behaviour Tejente.Knowledge.Shared.Application.LlmTask

  @max_question 200

  @impl true
  def version, do: "inverse-questions/1"

  @impl true
  def system,
    do:
      "You write the question an employee would ask whose answer is the given statement. " <>
        "One short, natural question per statement, in the statement's language. " <>
        "Do not copy the statement; do not include the answer in the question."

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
        "input" => %{
          "id" => "claim_1",
          "text" => "Ventilated facade insulation uses 8 cm mineral wool in zone B."
        },
        "output" => %{
          "id" => "claim_1",
          "question" => "What insulation do we use in ventilated facades in zone B?"
        }
      }
    ]
  end

  @impl true
  def prompt(%{claims: claims}), do: Enum.map_join(claims, "\n", &"#{&1.id}: #{&1.text}")

  @doc "A map claim id → question, or nil when nothing valid came back. Unknown ids are ignored."
  @impl true
  def parse(%{"questions" => questions}, %{claims: claims}) when is_list(questions) do
    asked = MapSet.new(claims, & &1.id)

    out =
      Enum.reduce(questions, %{}, fn
        %{"id" => id, "question" => q}, acc when is_binary(id) and is_binary(q) ->
          q = String.trim(q)

          if MapSet.member?(asked, id) and q != "" and String.length(q) <= @max_question,
            do: Map.put(acc, id, q),
            else: acc

        _other, acc ->
          acc
      end)

    if map_size(out) > 0, do: out
  end

  def parse(_raw, _input), do: nil

  @impl true
  def input_from_json(%{"claims" => claims}),
    do: %{claims: Enum.map(claims, &%{id: &1["id"], text: &1["text"]})}

  @impl true
  def output_to_json(out), do: out
end
