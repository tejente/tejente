defmodule Tejente.Knowledge.Test.LinkedImportWorld do
  @moduledoc """
  An import of two claims, the fixing (`from`) that uses the wool (`to`), whose wool also has a pending
  link to a norm in doubt (SPRINT-153). It goes through the ports only, so it runs on both adapters.
  `site` is one more area, where a claim can be alone.
  """
  import ExUnit.Assertions
  import Tejente.Knowledge.Test.Fixture, only: [req: 0, tx: 1]

  alias Tejente.Knowledge.Claims.Application.{Decide, MoveClaim}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.ScriptedLlm

  @location "drive://facades.txt"
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @anchors "The wool is fixed with stainless steel anchors."
  @norm "CTE DB-HE: maximum transmittance in zone B is 0.41."

  def location, do: @location

  def areas do
    site = %Area{id: "site", owner: "role:partner", policy: Fixture.policy(level: :open)}
    Fixture.areas() ++ [site]
  end

  @doc """
  The norm disputed and both claims of the import proposed, the wool with its pending link to the norm.
  Answers `%{job, norm, from, to}`.
  """
  def build(w) do
    norm = Fixture.active_claim(w, area: "regulations", text: @norm)

    {:ok, _} =
      Dispute.run(w.d, "pedro", %{request_id: req(), id: norm, type: :doubtful, reason: "Old."})

    job = import!(w)
    proposed = w.d.claims.list(w.d.scope, %{source_location: @location, states: [:proposed]})
    [from, to] = for text <- [@anchors, @wool], do: Enum.find(proposed, &(&1.text == text)).id
    suggest(w, to, norm)

    %{job: job, norm: norm, from: from, to: to}
  end

  def suggest(w, id, target) do
    links = [%{to: target, type: :depends_on}]
    :ok = w.d.claims.save(tx(w.d), %{claim(w, id) | pending_links: links})
  end

  def claim(w, id), do: w.d.claims.get(w.d.scope, id)

  defp import!(w) do
    model(w)

    {:ok, r} =
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: "building-solutions",
        source: %{
          location: @location,
          file: %{
            content: "# Facades\n#{@wool} #{@anchors}",
            name: "facades.txt",
            media_type: "text/plain"
          }
        }
      })

    {:ok, _} = RunImports.run(w.d)
    r.job_id
  end

  defp model(w) do
    ScriptedLlm.respond(w.env, fn req ->
      if String.starts_with?(req.system, "You find the links"),
        do: %{"links" => [link(req.prompt)]},
        else: %{"claims" => Enum.map([@wool, @anchors], &%{"text" => &1, "excerpt" => &1})}
    end)
  end

  defp link(prompt) do
    ids =
      for line <- String.split(prompt, "\n"),
          [id, text] <- [String.split(line, ": ", parts: 2)],
          into: %{},
          do: {text, id}

    %{
      "from" => ids[@anchors],
      "to" => ids[@wool],
      "type" => "uses",
      "confidence" => 0.9,
      "reason" => "The text says so."
    }
  end

  def approval(w, id, actor \\ "ana") do
    cmd = %{request_id: req(), ids: [id], action: :approve}
    {:ok, %{results: [result]}} = Decide.run(w.d, actor, cmd)
    result
  end

  def approve!(w, id, actor \\ "ana") do
    result = approval(w, id, actor)
    assert result.ok, inspect(result)
    result
  end

  @doc "A claim of `projects` that uses `id`."
  def dependent(w, id, text \\ "The Ruzafa canopy hangs from these fixings.") do
    dependent = Fixture.active_claim(w, area: "projects", text: text)

    {:ok, _} =
      Link.run(w.d, "marta", %{request_id: req(), from: dependent, to: id, type: :uses})

    dependent
  end

  def move!(w, id, area) do
    {:ok, %{status: :moved}} =
      MoveClaim.run(w.d, "ana", %{request_id: req(), id: id, area: area, reason: "On site."})
  end

  def edges(w, from) do
    w.d.graph.walk(w.d.scope, from, %{direction: :up, depth: 1, types: [:uses]})
  end

  def suspect_of?(w, id, root) do
    claim = claim(w, id)
    claim.state == :suspect and Enum.any?(claim.suspicion_causes, &(&1.root == root))
  end
end
