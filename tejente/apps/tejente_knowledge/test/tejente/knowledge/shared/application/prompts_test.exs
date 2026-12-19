defmodule Tejente.Knowledge.Shared.Application.PromptsTest do
  @moduledoc """
  Prompts are pinned byte for byte by `test/fixtures/prompts.json`, except
  `extract_claims`: since ADR-039 it also asks for the claim's phrasings when the caller sets
  `questions: true`, so its version, system and schema in the fixture include that.
  """
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Application.Prompts.{
    ExtractClaims,
    InverseQuestions,
    VerifyClaims
  }

  @fixture Path.expand("../../../../fixtures/prompts.json", __DIR__)
           |> File.read!()
           |> JSON.decode!()

  @tasks [
    {"extract_claims", ExtractClaims},
    {"inverse_questions", InverseQuestions},
    {"verify_claims", VerifyClaims}
  ]

  for {key, task} <- @tasks do
    test "IN1 #{key}: version, system text, schema and examples are identical" do
      fixture = @fixture[unquote(key)]
      task = unquote(task)
      assert task.version() == fixture["version"]
      assert task.system() == fixture["system"]
      assert task.schema() == fixture["schema"]
      assert task.examples() == fixture["examples"]
    end

    test "IN1 #{key}: builds the same prompt and parses as the fixture says" do
      fixture = @fixture[unquote(key)]
      task = unquote(task)

      for %{"input" => input, "prompt" => prompt} <- fixture["prompts"],
          do: assert(task.prompt(task.input_from_json(input)) == prompt)

      for %{"input" => input, "raw" => raw, "output" => output} <- fixture["parses"] do
        parsed = task.parse(raw, task.input_from_json(input))
        assert task.output_to_json(parsed) == output, inspect(raw)
      end
    end
  end
end
