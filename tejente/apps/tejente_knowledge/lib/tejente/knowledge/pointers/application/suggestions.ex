defmodule Tejente.Knowledge.Pointers.Application.Suggestions do
  @moduledoc """
  The pointers that fit the text of a claim being proposed (SPRINT-027, ADR-064): by meaning, at most 3, none
  below `pointer_suggestion_threshold`. Only active pointers the actor sees (their area and their destination:
  what is invisible does not exist). It only suggests: linking is `pointer link`, by the owner of the area of the
  pointer. A failure yields an empty list and breaks nothing.
  """
  alias Tejente.Knowledge.Pointers.Application.Support
  alias Tejente.Knowledge.Shared.Application.Deps

  @max 3
  @short 200

  @spec for_vector(Deps.t(), map(), [float()]) :: [map()]
  def for_vector(%Deps{} = d, actor, vector) do
    seen =
      for pointer <- d.pointers.list(d.scope, %{states: [:active]}),
          Support.visible?(d, actor, pointer, d.scope),
          into: %{},
          do: {pointer.id, pointer}

    if seen == %{}, do: [], else: nearest(d, seen, vector)
  rescue
    _ -> unavailable()
  catch
    _, _ -> unavailable()
  end

  defp nearest(d, seen, vector) do
    d.vectors.nearest(d.scope, vector, @max, %{kinds: [:pointer], ids: Map.keys(seen)})
    |> Enum.filter(&(&1.score >= d.config.pointer_suggestion_threshold))
    |> Enum.take(@max)
    |> Enum.map(&suggestion(d, seen[&1.id], &1.score))
  end

  defp suggestion(d, pointer, score) do
    %{
      id: pointer.id,
      name: pointer.name,
      description: short(pointer.description),
      kind: d.entities.get(d.scope, pointer.destination).kind,
      similarity: score
    }
  end

  defp short(text) do
    if String.length(text) > @short, do: String.slice(text, 0, @short - 1) <> "…", else: text
  end

  defp unavailable do
    :telemetry.execute([:knowledge, :pointers, :suggest_error], %{count: 1}, %{})
    []
  end
end
