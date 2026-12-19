# What suggesting links costs an import, with the real model (plan 2026-12-14-ingest-suggested-links,
# task 5; IN18). It runs the real `Ingest` and `RunImports` over the in-memory test doubles, with
# `OpenRouterLlm` as the model, on the synthetic document of `Tejente.Knowledge.Test.FixtureDocument`, with
# `suggest_links: :off` and `:document` taking turns, and prints the median time of each.
#
#     OPENROUTER_API_KEY=... MIX_ENV=test mix run --no-start scripts/measure_suggested_links.exs
#
# Options (environment): TEJENTE_RUNS (rounds per mode, default 3), TEJENTE_LLM_MODEL (default
# `anthropic/claude-haiku-5.5`). It sends only the synthetic document; nothing of any network.
# Each round costs about 12 calls (4 extractions, 4 phrasings and, with links, 4 more) per mode.
# A single-segment document is measured too: there the phrasings come inside the extraction call,
# so the links call has nothing to run beside and adds a whole call.

alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouter, OpenRouterLlm, Settings}
alias Tejente.Knowledge.Test.{Fixture, FixtureDocument}
alias Tejente.Knowledge.Test.InMemory.OMap

for app <- [:crypto, :public_key, :ssl, :inets], do: {:ok, _} = Application.ensure_all_started(app)

key = System.get_env("OPENROUTER_API_KEY") || raise "Set OPENROUTER_API_KEY"
model = System.get_env("TEJENTE_LLM_MODEL") || Settings.default_llm_model()
runs = String.to_integer(System.get_env("TEJENTE_RUNS", "3"))

Application.put_env(:tejente_knowledge, OpenRouter, api_key: key, llm_model: model, usage_log: nil)

# One call first: a key over its limit or a wrong model would otherwise give an import with no
# claims in a few milliseconds, which looks like a result and is not.
probe = %{
  system: ~s(Answer with the JSON object {"ok": true}.),
  prompt: "ping",
  schema: %{"type" => "object", "properties" => %{"ok" => %{"type" => "boolean"}}},
  examples: nil,
  operation: "measure-links/probe"
}

case OpenRouterLlm.generate(%Tejente.Knowledge.Shared.Domain.Scope{network_id: "probe"}, probe) do
  {:ok, _} -> :ok
  {:error, message} -> raise "The model does not answer: #{message}"
end

single = FixtureDocument.sections() |> Enum.take(1)

documents = [
  {"four segments", FixtureDocument.text()},
  {"one segment",
   Enum.map_join(single, "\n\n", fn {t, ss} -> "# #{t}\n" <> Enum.join(ss, " ") end)}
]

measure = fn text, suggest ->
  w = Fixture.setup(config: [suggest_links: suggest])
  d = %{w.d | llm: OpenRouterLlm}

  {:ok, _} =
    Ingest.run(d, "ana", %{
      request_id: Fixture.req(),
      area: "building-solutions",
      source: %{
        location: "drive://fixture.txt",
        file: %{content: text, name: "fixture.txt", media_type: "text/plain"}
      }
    })

  {micros, {:ok, result}} = :timer.tc(fn -> RunImports.run(d) end)
  [job] = OMap.values(Fixture.db(w).imports)

  if result.failed != [] or job.counts.proposed == 0,
    do: raise("Nothing was proposed (#{inspect(job.error)}): the model's answers were lost")

  %{
    ms: micros / 1000,
    proposed: job.counts.proposed,
    links: length(job.links || []),
    dropped: job.counts[:links_dropped] || 0
  }
end

median = fn xs ->
  sorted = Enum.sort(xs)
  Enum.at(sorted, div(length(sorted), 2))
end

IO.puts("model: #{model}, rounds: #{runs}\n")

for {label, text} <- documents do
  rounds = for _ <- 1..runs, do: {measure.(text, :off), measure.(text, :document)}

  for {{off, on}, i} <- Enum.with_index(rounds, 1) do
    IO.puts(
      "  #{label} round #{i}: off #{round(off.ms)} ms (#{off.proposed} claims), " <>
        "document #{round(on.ms)} ms (#{on.proposed} claims, #{on.links} links, #{on.dropped} dropped)"
    )
  end

  off = median.(Enum.map(rounds, &elem(&1, 0).ms))
  on = median.(Enum.map(rounds, &elem(&1, 1).ms))
  pct = Float.round((on / off - 1) * 100, 1)
  verdict = if on <= off * 1.15, do: "within IN18", else: "OVER the 15 % of IN18"

  IO.puts("#{label}: median off #{round(off)} ms, document #{round(on)} ms: #{pct} % (#{verdict})\n")
end
