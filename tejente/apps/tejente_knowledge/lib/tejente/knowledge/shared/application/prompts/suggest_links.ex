defmodule Tejente.Knowledge.Shared.Application.Prompts.SuggestLinks do
  @moduledoc """
  Prompt: which of a segment's new claims rely on, use or apply another claim (IN13).
  The links always leave the new claim (L2); the targets are the segment's other
  claims or active claims the importer can see (L4). The caller gives every claim and target an
  opaque id and maps the answer back, so a model never sees or invents a real claim id.

  The answer is never trusted (IN14): `parse/2` drops what does not fit, and returns `nil` when
  nothing valid is left. Which links survive (threshold, limit of three, existing edges) is the
  caller's filter (L5), not the parser's.
  """
  @behaviour Tejente.Knowledge.Shared.Application.LlmTask

  alias Tejente.Knowledge.Shared.Application.Prompts.ExtractClaims

  @types ~w(depends_on uses applies)
  @max_reason 200

  @impl true
  def version, do: "suggest-links/1"

  @impl true
  def system,
    do:
      "You find the links from new statements to other statements. A link always goes from the " <>
        "new claim to a target (or to another new claim of the list), never the other way round. " <>
        "Types: " <>
        "depends_on: the new claim is only true if the target is true, and it must be reviewed " <>
        "when the target changes (\"Facades in zone B use 8 cm wool\" depends_on \"Zone B " <>
        "requires a transmittance of 0.41\"). " <>
        "uses: the new claim uses what the target describes or provides (\"The crew fixes the " <>
        "wool with the anchor system A\" uses \"Anchor system A\"). " <>
        "applies: the new claim applies a rule or a norm that the target states. " <>
        "Suggest a link only if the text says so or it follows directly from it; being on the " <>
        "same subject is not enough. At most three per claim, the most certain first. Give the " <>
        "confidence from 0 to 1 and one short reason in the language of the statements. " <>
        "Use only the ids you are given."

  @impl true
  def schema do
    %{
      "type" => "object",
      "required" => ["links"],
      "properties" => %{
        "links" => %{
          "type" => "array",
          "items" => %{
            "type" => "object",
            "required" => ["from", "to", "type", "confidence", "reason"],
            "properties" => %{
              "from" => %{"type" => "string"},
              "to" => %{"type" => "string"},
              "type" => %{"type" => "string", "enum" => @types},
              "confidence" => %{"type" => "number", "minimum" => 0, "maximum" => 1},
              "reason" => %{"type" => "string", "maxLength" => @max_reason}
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
          "claims" => [%{"id" => "n0", "text" => "Roofs in zone B use EPDM membranes."}],
          "targets" => [%{"id" => "t0", "text" => "Zone B requires a waterproofing class W3."}]
        },
        "output" => %{
          "from" => "n0",
          "to" => "t0",
          "type" => "depends_on",
          "confidence" => 0.85,
          "reason" => "The membrane is chosen to meet the class the zone requires."
        }
      }
    ]
  end

  @impl true
  def prompt(%{claims: claims, targets: targets}) do
    new = "New claims:\n" <> Enum.map_join(claims, "\n", &"#{&1.id}: #{&1.text}")

    if targets == [],
      do: new,
      else: new <> "\n\nTargets:\n" <> Enum.map_join(targets, "\n", &"#{&1.id}: #{&1.text}")
  end

  @doc """
  A map new-claim id → its links, most confident first (`%{to, type, confidence, reason}`), or
  `nil` when nothing valid came back.
  """
  @impl true
  def parse(%{"links" => links}, %{claims: claims, targets: targets}) when is_list(links) do
    from_ids = MapSet.new(claims, & &1.id)
    to_ids = MapSet.union(from_ids, MapSet.new(targets, & &1.id))

    out =
      links
      |> Enum.flat_map(&valid(&1, from_ids, to_ids))
      |> best_per_pair()
      |> Enum.sort_by(&{-&1.confidence, &1.from, &1.to})
      |> no_mutual_dependency()
      |> Enum.group_by(& &1.from, &Map.delete(&1, :from))

    if map_size(out) > 0, do: out
  end

  def parse(_raw, _input), do: nil

  defp valid(%{"from" => from, "to" => to, "type" => type} = raw, from_ids, to_ids)
       when is_binary(from) and is_binary(to) and is_binary(type) do
    with true <- from != to and MapSet.member?(from_ids, from) and MapSet.member?(to_ids, to),
         true <- type in @types,
         {:ok, confidence} <- confidence(raw["confidence"]),
         {:ok, reason} <- reason(raw["reason"]) do
      [
        %{
          from: from,
          to: to,
          type: String.to_existing_atom(type),
          confidence: confidence,
          reason: reason
        }
      ]
    else
      _ -> []
    end
  end

  defp valid(_other, _from_ids, _to_ids), do: []

  defp confidence(c) when is_number(c) and c >= 0 and c <= 1, do: {:ok, c}
  defp confidence(_other), do: :error

  defp reason(r) when is_binary(r) do
    r = String.trim(r)

    if r != "" and String.length(r) <= @max_reason and not ExtractClaims.remnant?(r),
      do: {:ok, r},
      else: :error
  end

  defp reason(_other), do: :error

  defp best_per_pair(links) do
    links
    |> Enum.group_by(&{&1.from, &1.to})
    |> Enum.map(fn {_pair, same} -> Enum.max_by(same, & &1.confidence) end)
  end

  # `a depends_on b` and `b depends_on a` between two claims of the same import is a cycle; the
  # more confident one wins. Longer cycles are checked when the links are created (L7).
  defp no_mutual_dependency(links) do
    Enum.reduce(links, [], fn l, kept ->
      mutual? =
        l.type == :depends_on and
          Enum.any?(kept, &(&1.type == :depends_on and &1.from == l.to and &1.to == l.from))

      if mutual?, do: kept, else: kept ++ [l]
    end)
  end

  @impl true
  def input_from_json(%{"claims" => claims, "targets" => targets}),
    do: %{
      claims: Enum.map(claims, &%{id: &1["id"], text: &1["text"]}),
      targets: Enum.map(targets, &%{id: &1["id"], text: &1["text"]})
    }

  @impl true
  def output_to_json(out), do: out
end
