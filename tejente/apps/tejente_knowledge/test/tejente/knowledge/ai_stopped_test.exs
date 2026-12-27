defmodule Tejente.Knowledge.AiStoppedTest do
  # AIK10, AIK11: when the AI of a network is stopped whoever asked is told why, what is best effort writes
  # nothing and is tried again, and an import waits for it instead of failing.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Gaps.Application.ExpectQuestions
  alias Tejente.Knowledge.Ingest.Application.{Ingest, ListImports, RunImports}
  alias Tejente.Knowledge.Search.Application.{Explore, IndexAliases}
  alias Tejente.Knowledge.Shared.Application.Prompts.{ClaimQuestions, SuggestLinks}
  alias Tejente.Knowledge.Shared.Domain.{AiStopped, DomainError}
  alias Tejente.Knowledge.Test.AiGate
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedJudge, ScriptedLlm}

  @alpha "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @beta "Flat roof waterproofing uses EPDM membranes on every project."
  @two_segments "# Facades\n#{@alpha}\n\n# Roofs\n#{@beta}"

  defp world(config \\ %{}) do
    w = Tejente.Knowledge.Test.Fixture.setup(config: config)

    ScriptedLlm.respond(w.env, fn req ->
      claims =
        for text <- [@alpha, @beta],
            String.contains?(req.prompt, text),
            do: %{"text" => text, "excerpt" => text}

      %{"claims" => claims, "links" => [], "questions" => []}
    end)

    %{w | d: AiGate.deps(w.d)}
  end

  defp ingest(w, text) do
    {:ok, %{job_id: id}} =
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: "building-solutions",
        source: %{
          location: "drive://note.md",
          file: %{content: text, name: "note.md", media_type: "text/markdown"}
        }
      })

    id
  end

  defp decide(w, id, action) do
    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "ana", %{request_id: req(), ids: [id], action: action})

    :ok
  end

  defp run(w) do
    {:ok, result} = RunImports.run(w.d)
    result
  end

  defp job(w, id), do: OMap.get(db(w).imports, id)

  defp proposed(w),
    do:
      db(w).claims
      |> OMap.values()
      |> Enum.filter(&(&1.state == :proposed))
      |> Enum.map(& &1.text)
      |> Enum.sort()

  for code <- [:ai_credit_exhausted, :network_ai_key_missing] do
    test "AIK11 an import stopped by #{code} at its second segment keeps the first and waits" do
      w = world()
      AiGate.stop(w.env, unquote(code), at: 2)
      id = ingest(w, @two_segments)

      for _ <- 1..5, do: assert(%{pending: [^id], failed: [], finished: []} = run(w))

      message = AiStopped.error(unquote(code)).message

      assert %{attempts: 0, next_segment: 1, status: :running, error: ^message} = job(w, id)
      assert %{failure: %{code: unquote(code)}} = job(w, id).counts
      assert proposed(w) == [@alpha]

      {:ok, %{imports: [listed]}} = ListImports.run(w.d, "ana")
      assert listed.error == message
      assert listed.counts.failure.code == unquote(code)

      AiGate.lift(w.env)
      assert %{finished: [^id]} = run(w)
      assert proposed(w) == Enum.sort([@alpha, @beta])
      assert %{status: :done, error: nil, attempts: 0} = job(w, id)
      refute Map.has_key?(job(w, id).counts, :failure)
    end
  end

  test "AIK11 an import stopped before it is read waits too, and starts once the AI is back" do
    w = world()
    AiGate.stop(w.env, :instance_ai_credit_exhausted)
    id = ingest(w, @two_segments)

    for _ <- 1..4, do: assert(%{pending: [^id], failed: []} = run(w))
    assert %{attempts: 0, status: :pending, next_segment: 0} = job(w, id)
    assert %{failure: %{code: :instance_ai_credit_exhausted}} = job(w, id).counts

    AiGate.lift(w.env)
    assert %{finished: [^id]} = run(w)
    assert length(proposed(w)) == 2
  end

  test "AIK11 any other failure of the model still spends an attempt and fails the import" do
    w = world()
    ScriptedLlm.respond(w.env, fn _ -> raise "the model is down" end)
    id = ingest(w, @two_segments)

    for _ <- 1..2, do: assert(%{pending: [^id]} = run(w))
    assert %{failed: [^id]} = run(w)
    assert %{attempts: 3} = job(w, id)
  end

  test "AIK11 an import that waits to be read flags the claims of an older version only once" do
    w = world()
    first = ingest(w, @alpha)
    assert %{finished: [^first]} = run(w)
    [claim] = OMap.values(db(w).claims)
    :ok = decide(w, claim.id, :approve)

    AiGate.stop(w.env, :ai_credit_exhausted)
    id = ingest(w, @two_segments)
    assert %{pending: [^id]} = run(w)
    assert db(w).claims |> OMap.get(claim.id) |> Map.fetch!(:state) == :suspect

    :ok = decide(w, claim.id, :renew)
    {events, notices} = {length(db(w).events), length(db(w).outbox)}

    for _ <- 1..2, do: assert(%{pending: [^id]} = run(w))

    assert OMap.get(db(w).claims, claim.id).state == :active
    assert {length(db(w).events), length(db(w).outbox)} == {events, notices}

    AiGate.lift(w.env)
    assert %{finished: [^id]} = run(w)
    assert OMap.get(db(w).claims, claim.id).state == :active
  end

  test "AIK11 an import stopped between the extraction and the links leaves no message nor task" do
    w = world(%{questions_inline: :never})
    AiGate.stop(w.env, :ai_credit_exhausted, only: ClaimQuestions.system())
    id = ingest(w, "#{@alpha} #{@beta}")

    assert %{pending: [^id]} = run(w)
    assert %{failure: %{code: :ai_credit_exhausted}} = job(w, id).counts
    refute_receive _, 500
  end

  test "AIK11 the suggested links of an import stay best effort" do
    w = world()
    AiGate.stop(w.env, :ai_credit_exhausted, only: SuggestLinks.system())
    id = ingest(w, "#{@alpha} #{@beta}")

    assert %{finished: [^id]} = run(w)
    assert length(proposed(w)) == 2
    assert %{links_failed: 1} = job(w, id).counts
  end

  test "AIK11 the phrasings sweep writes nothing and is tried again later" do
    w = world()
    claim = active_claim(w, area: "building-solutions", text: @alpha)

    ScriptedLlm.respond(w.env, fn _ ->
      %{"questions" => [%{"id" => claim, "question" => "Ventilated facade mineral wool zone B?"}]}
    end)

    AiGate.stop(w.env, :ai_credit_exhausted)
    before = db(w).lexical

    assert {:ok, %{skipped: :no_model, indexed: 0}} = IndexAliases.run(w.d, claim)
    assert db(w).lexical == before

    # stopped between the model and the embedder: the questions are there, their vectors are not
    AiGate.lift(w.env)
    :ok = w.d.questions.save(w.d.scope, claim, 1, ["Which wool in a ventilated facade?"])
    AiGate.stop(w.env, :instance_ai_credit_exhausted)
    assert {:ok, %{skipped: :no_model, indexed: 0}} = IndexAliases.run(w.d, claim)
    assert db(w).lexical == before

    AiGate.lift(w.env)
    assert {:ok, %{indexed: 1}} = IndexAliases.run(w.d, claim)
  end

  test "AIK10 explore tells why instead of answering that the model is not there" do
    w = world()
    active_claim(w, area: "building-solutions", text: @alpha)
    AiGate.stop(w.env, :ai_credit_exhausted)

    assert {:error, %DomainError{code: :ai_credit_exhausted}} =
             Explore.run(w.d, "ana", %{mode: :answerable})
  end

  test "AIK10 expect_questions with the judge refused gives the error and declares no gap" do
    w = world()
    active_claim(w, area: "building-solutions", text: @alpha)
    ScriptedJudge.respond(w.env, fn _, _ -> {:error, :ai_credit_exhausted} end)

    assert {:error, %DomainError{code: :ai_credit_exhausted}} =
             ExpectQuestions.run(w.d, "ana", %{
               request_id: req(),
               area: "building-solutions",
               questions: [@alpha]
             })

    assert OMap.values(db(w).gaps) == []
  end
end
