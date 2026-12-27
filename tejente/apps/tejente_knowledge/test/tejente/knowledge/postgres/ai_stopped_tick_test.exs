defmodule Tejente.Knowledge.Postgres.AiStoppedTickTest do
  # AIK11: the network whose AI is stopped does not stop the tick of the others.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Test.{AiGate, InMemory, Postgres}
  alias Tejente.Knowledge.Test.InMemory.{Env, ScriptedLlm}

  @moduletag :postgres

  @text "Flat roof waterproofing uses EPDM membranes on every project."

  setup_all do: Postgres.real_connections()

  setup do
    w = Tejente.Knowledge.Test.Fixture.setup()
    Env.add_network(w.env, "globex", %{areas: areas(), actors: actors()})

    ScriptedLlm.respond(w.env, fn _ ->
      %{"claims" => [%{"text" => @text, "excerpt" => @text}], "questions" => []}
    end)

    %{w: w}
  end

  defp deps(w, network), do: AiGate.deps(InMemory.deps(w.env, network))

  test "AIK11 in a run with two networks the stopped one does not prevent the other", %{w: w} do
    jobs =
      for network <- ["acme", "globex"], into: %{} do
        {:ok, %{job_id: id}} =
          Ingest.run(deps(w, network), "ana", %{
            request_id: req(),
            area: "building-solutions",
            source: %{
              location: "drive://note.txt",
              file: %{content: @text, name: "note.txt", media_type: "text/plain"}
            }
          })

        {network, id}
      end

    AiGate.stop(w.env, :ai_credit_exhausted, network: "acme")

    %{status: :ran, networks: networks} =
      Scheduler.tick(:run_imports,
        handle: w.env,
        deps: &deps(w, &1),
        network_status: InMemory.NetworkStatus
      )

    waiting = jobs["acme"]
    done = jobs["globex"]
    assert {:ok, %{pending: [^waiting], finished: []}} = networks["acme"]
    assert {:ok, %{pending: [], finished: [^done]}} = networks["globex"]
  end
end
