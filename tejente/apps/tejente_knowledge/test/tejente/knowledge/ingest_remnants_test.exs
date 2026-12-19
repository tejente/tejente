defmodule Tejente.Knowledge.IngestRemnantsTest do
  # Request 8: the extractor glued the start of the next JSON fields to the tail of `text` (ADR-050).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Shared.Application.Prompts.ExtractClaims
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  # The four texts the ingest of the acta proposed on 2026-12-13, verbatim, with a literal excerpt.
  @dirty [
    {"\"La instalación y puesta en marcha del servicio cuesta entre 1.500 y 3.000 euros, es un pago único e incluye despliegue, áreas, roles, carga inicial de documentos y formación.','tags':[\"",
     "La instalación y puesta en marcha del servicio cuesta entre 1.500 y 3.000 euros",
     "La instalación y puesta en marcha del servicio cuesta entre 1.500 y 3.000 euros, es un pago único e incluye despliegue, áreas, roles, carga inicial de documentos y formación."},
    {"\"La cuota mensual cuesta entre 149 y 299 euros por empresa, no por usuario, para que todo el equipo pueda usar el servicio sin penalización.','tags':[\"",
     "La cuota mensual cuesta entre 149 y 299 euros por empresa",
     "La cuota mensual cuesta entre 149 y 299 euros por empresa, no por usuario, para que todo el equipo pueda usar el servicio sin penalización."},
    {"\"Se valora un modelo que automatiza un despliegue personalizado por empresa en una máquina virtual pequeña y cobra una cuota mensual.','questions':[\"",
     "un despliegue personalizado por empresa en una máquina virtual pequeña",
     "Se valora un modelo que automatiza un despliegue personalizado por empresa en una máquina virtual pequeña y cobra una cuota mensual."},
    {"\"Los embeddings de búsqueda son baratos y los absorbe la cuota.','questions':[]}]}o:\"",
     "Los embeddings de búsqueda son baratos",
     "Los embeddings de búsqueda son baratos y los absorbe la cuota."}
  ]

  @doc_text Enum.join(
              [
                "# Acta",
                "La instalación y puesta en marcha del servicio cuesta entre 1.500 y 3.000 euros, " <>
                  "es un pago único e incluye despliegue, áreas, roles, carga inicial de documentos y formación.",
                "La cuota mensual cuesta entre 149 y 299 euros por empresa, no por usuario, para que " <>
                  "todo el equipo pueda usar el servicio sin penalización.",
                "Se valora un modelo que automatiza un despliegue personalizado por empresa en una " <>
                  "máquina virtual pequeña y cobra una cuota mensual.",
                "Los embeddings de búsqueda son baratos y los absorbe la cuota."
              ],
              "\n\n"
            )

  defp input,
    do:
      ExtractClaims.input_from_json(%{
        "area" => "projects",
        "otherAreas" => [],
        "context" => [],
        "title" => "Acta",
        "text" => @doc_text,
        "questions" => false,
        "guide" => []
      })

  test "the four contaminated statements of the acta come out clean" do
    raw = %{
      "claims" =>
        for({text, excerpt, _clean} <- @dirty, do: %{"text" => text, "excerpt" => excerpt})
    }

    parsed = ExtractClaims.parse(raw, input())

    assert Enum.map(parsed, & &1.text) == Enum.map(@dirty, &elem(&1, 2))

    for c <- parsed do
      refute ExtractClaims.remnant?(c.text)
      refute ExtractClaims.remnant?(c.excerpt)
    end
  end

  test "a statement that only carries the remnant is dropped, and a clean one is untouched" do
    raw = %{
      "claims" => [
        %{"text" => "\"','tags':[\"", "excerpt" => "something"},
        %{"text" => "\"Just do it\" is the motto.", "excerpt" => "Just do it"}
      ]
    }

    assert [%{text: "\"Just do it\" is the motto."}] = ExtractClaims.parse(raw, input())
    assert ExtractClaims.clean("\"Just do it\" is the motto.") == "\"Just do it\" is the motto."
  end

  test "questions, tags and the reason of a moved area cannot carry the remnant either" do
    raw = %{
      "claims" => [
        %{
          "text" => "The client asked for a darker colour.",
          "excerpt" => "The client asked for a darker colour",
          "tags" => ["colour", "colour','tags':["],
          "questions" => ["What colour did the client ask for?", "\"…','questions':[\""],
          "area" => "building-solutions",
          "areaReason" => "project detail','tags':[\""
        }
      ]
    }

    assert [claim] = ExtractClaims.parse(raw, input())
    assert claim.tags == ["colour"]
    assert claim.questions == ["What colour did the client ask for?"]
    refute Map.has_key?(claim, :area)
  end

  defp world, do: Tejente.Knowledge.Test.Fixture.setup()

  defp model(w, claims) do
    ScriptedLlm.respond(w.env, fn _req -> %{"claims" => claims} end)
  end

  defp file(text), do: %{content: text, name: "acta.md", media_type: "text/plain"}

  defp ingest(w, cmd) do
    {:ok, r} = Ingest.run(w.d, "marta", Map.put(cmd, :request_id, req()))
    r
  end

  defp imported(w, job),
    do:
      db(w)
      |> Map.get(:claims)
      |> OMap.values()
      |> Enum.filter(&(&1.import && &1.import.job == job))

  test "an ingest of the contaminated extraction proposes the statements alone" do
    w = world()
    model(w, for({text, excerpt, _clean} <- @dirty, do: %{"text" => text, "excerpt" => excerpt}))

    %{job_id: job} =
      ingest(w, %{area: "projects", source: %{location: "drive://acta.md", file: file(@doc_text)}})

    assert {:ok, %{finished: [^job], failed: [], pending: []}} = RunImports.run(w.d)
    claims = imported(w, job)

    assert Enum.map(claims, & &1.text) == Enum.map(@dirty, &elem(&1, 2))
    for c <- claims, do: refute(ExtractClaims.remnant?(c.text))
  end

  test "a pre_extracted claim with the remnant is never proposed" do
    w = world()
    excerpt = "Los embeddings de búsqueda son baratos"

    %{job_id: job} =
      ingest(w, %{
        area: "projects",
        mode: :pre_extracted,
        source: %{location: "local://notes"},
        claims: [
          %{
            text: "Los embeddings son baratos.",
            excerpt: excerpt,
            excerpt_fingerprint: TargetKind.fingerprint(excerpt)
          },
          %{
            text: elem(hd(@dirty), 0),
            excerpt: excerpt,
            excerpt_fingerprint: TargetKind.fingerprint(excerpt)
          }
        ]
      })

    RunImports.run(w.d)
    claims = imported(w, job)

    assert Enum.map(claims, & &1.text) == ["Los embeddings son baratos."]
  end
end
