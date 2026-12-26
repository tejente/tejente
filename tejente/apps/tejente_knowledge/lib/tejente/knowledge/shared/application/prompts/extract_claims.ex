defmodule Tejente.Knowledge.Shared.Application.Prompts.ExtractClaims do
  @moduledoc "Prompt: split a document segment into atomic claims, each with a literal excerpt (ingest, ADR-015)."
  @behaviour Tejente.Knowledge.Shared.Application.LlmTask

  @types ~w(fact rule decision definition procedure)
  @slug ~r/^[a-z0-9][a-z0-9-]*$/

  @impl true
  def version, do: "extract-claims/3"

  @impl true
  def system,
    do:
      "You extract atomic, self-contained statements from a company document. " <>
        "Each statement must be understandable without the document and must be supported by an excerpt " <>
        "copied LITERALLY from the text. Skip opinions, greetings and anything without business value. " <>
        "Write every statement in the same language as the document: never translate it. " <>
        "If a statement clearly belongs to another of the listed areas, set `area` and explain why in `areaReason`. " <>
        "When asked for questions, also write up to three different questions an employee would ask whose answer is the statement."

  @impl true
  def schema do
    %{
      "type" => "object",
      "required" => ["claims"],
      "properties" => %{
        "claims" => %{
          "type" => "array",
          "items" => %{
            "type" => "object",
            "required" => ["text", "excerpt"],
            "properties" => %{
              "text" => %{"type" => "string", "maxLength" => 1000},
              "excerpt" => %{"type" => "string", "maxLength" => 1000},
              "claimType" => %{"enum" => @types},
              "tags" => %{"type" => "array", "items" => %{"type" => "string"}},
              "area" => %{"type" => "string"},
              "areaReason" => %{"type" => "string"},
              "questions" => %{
                "type" => "array",
                "maxItems" => 3,
                "items" => %{"type" => "string", "maxLength" => 200}
              }
            }
          }
        }
      }
    }
  end

  @impl true
  def examples, do: nil

  @impl true
  def prompt(i) do
    [
      "Target area: #{i.area}. Other areas: #{none_if_empty(Enum.join(i.other_areas, ", "))}.",
      if(i[:questions],
        do:
          "For each statement, also write up to three questions an employee would ask whose answer it is: different wordings, same language as the document.",
        else: ""
      ),
      if(i.context != [], do: "Context: #{Enum.join(i.context, ", ")}.", else: "")
    ]
    |> Enum.concat(Enum.map(i.guide, &example/1))
    |> Enum.concat(before(i))
    |> Enum.concat([if(i[:title], do: "# #{i.title}", else: ""), i.text])
    |> Enum.concat(following(i))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
  end

  # A document with pages is read with what is around the segment (ADR-098). It is text of the
  # document, so it goes where the segment goes, marked as context only; the import checks that each
  # excerpt starts in the segment whatever the model makes of the marks.
  defp before(i) do
    [
      if(i[:last_title], do: "Last heading before this text (context only): #{i.last_title}"),
      if(i[:before],
        do:
          "Text just before, as context only: take no statement and no excerpt from it.\n" <>
            "#{i.before}\nEnd of that context. The text to extract from starts here."
      )
    ]
  end

  defp following(i) do
    [
      if(i[:after],
        do:
          "End of the text to extract from. The text that follows is context only: an excerpt may " <>
            "run on into it, but no statement starts there.\n#{i.after}"
      )
    ]
  end

  defp none_if_empty(""), do: "none"
  defp none_if_empty(areas), do: areas

  defp example(g),
    do:
      ~s|Example (#{g.kind}): "#{g.claim_text}"| <> if(g[:reason], do: " — #{g.reason}", else: "")

  # A model sometimes closes the JSON it is writing inside a string: the statement arrives with the
  # opening of the next fields glued to its tail, like `','tags':[` or `','questions':[]}]}`. That
  # is not part of the statement (ADR-050).
  @remnant ~r/["']\s*,\s*["']\s*(?:tags|questions|excerpt|claimType|areaReason|area|text|claims)\s*["']\s*:/

  @doc "Whether a value carries the tail of the JSON structure the model was writing (ADR-050)."
  @spec remnant?(term()) :: boolean()
  def remnant?(value) when is_binary(value), do: Regex.match?(@remnant, value)
  def remnant?(_value), do: false

  @doc "The statement alone: with the remnant cut off and the stray quotes of the corruption gone."
  @spec clean(String.t()) :: String.t()
  def clean(value) when is_binary(value) do
    case Regex.run(@remnant, value, return: :index) do
      [{at, _length} | _] -> value |> binary_part(0, at) |> strip_edges()
      nil -> String.trim(value)
    end
  end

  defp strip_edges(value) do
    value
    |> String.trim()
    |> String.trim("\"")
    |> String.trim("'")
    |> String.trim()
  end

  @impl true
  def parse(%{"claims" => claims}, input) when is_list(claims),
    do: Enum.flat_map(claims, &claim(&1, input))

  def parse(_raw, _input), do: nil

  defp claim(%{"text" => text, "excerpt" => excerpt} = c, input)
       when is_binary(text) and is_binary(excerpt) do
    text = clean(text)
    excerpt = clean(excerpt)

    if text == "" or excerpt == "" or remnant?(text) or remnant?(excerpt) or
         String.length(text) > 1000 or String.length(excerpt) > 1000 do
      []
    else
      [
        %{text: text, excerpt: excerpt}
        |> put_type(c)
        |> put_tags(c)
        |> put_area(c, input)
        |> put_questions(c)
      ]
    end
  end

  defp claim(_c, _input), do: []

  @type_atoms %{
    "fact" => :fact,
    "rule" => :rule,
    "decision" => :decision,
    "definition" => :definition,
    "procedure" => :procedure
  }

  defp put_type(claim, %{"claimType" => t}) when t in @types,
    do: Map.put(claim, :claim_type, @type_atoms[t])

  defp put_type(claim, _c), do: claim

  defp put_tags(claim, %{"tags" => tags}) when is_list(tags) do
    kept =
      Enum.filter(tags, &(is_binary(&1) and Regex.match?(@slug, &1) and not remnant?(&1)))

    Map.put(claim, :tags, kept)
  end

  defp put_tags(claim, _c), do: claim

  defp put_area(claim, %{"area" => area, "areaReason" => reason}, input)
       when is_binary(area) and is_binary(reason) do
    if area != input.area and area in input.other_areas and not remnant?(reason),
      do: Map.merge(claim, %{area: area, area_reason: String.trim(reason)}),
      else: claim
  end

  defp put_area(claim, _c, _input), do: claim

  # Optional: a claim without questions is imported anyway, they are generated later (ADR-039).
  defp put_questions(claim, %{"questions" => asked}) when is_list(asked) do
    questions =
      asked
      |> Enum.filter(&is_binary/1)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == "" or String.length(&1) > 200 or remnant?(&1)))
      |> Enum.uniq_by(&String.downcase/1)
      |> Enum.take(3)

    if questions == [], do: claim, else: Map.put(claim, :questions, questions)
  end

  defp put_questions(claim, _c), do: claim

  @impl true
  def input_from_json(json) do
    around =
      for {key, name} <- [last_title: "lastTitle", before: "before", after: "after"],
          json[name],
          into: %{},
          do: {key, json[name]}

    Map.merge(around, %{
      area: json["area"],
      other_areas: json["otherAreas"],
      context: json["context"],
      title: json["title"],
      text: json["text"],
      questions: json["questions"] == true,
      guide:
        Enum.map(
          json["guide"],
          &%{kind: &1["kind"], claim_text: &1["claimText"], reason: &1["reason"]}
        )
    })
  end

  @impl true
  def output_to_json(nil), do: nil

  def output_to_json(claims) do
    Enum.map(claims, fn c ->
      Map.new(c, fn
        {:claim_type, t} -> {"claimType", Atom.to_string(t)}
        {:area_reason, r} -> {"areaReason", r}
        {k, v} -> {Atom.to_string(k), v}
      end)
    end)
  end
end
