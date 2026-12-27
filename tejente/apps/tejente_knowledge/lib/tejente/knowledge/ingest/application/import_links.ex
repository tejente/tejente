defmodule Tejente.Knowledge.Ingest.Application.ImportLinks do
  @moduledoc """
  The links suggested for the claims of a segment (IN14). They never fail the import.
  """
  alias Tejente.Knowledge.Ingest.Application.Repeats
  alias Tejente.Knowledge.Shared.Application.{AskLlm, Context}
  alias Tejente.Knowledge.Shared.Application.Prompts.SuggestLinks

  # What the model suggests for the claims of one segment (L1), cut down to the few likely ones
  # (L5). With `suggest_links: :document` the targets are the segment's own claims; with
  # `:network` they also include the active claims the importer can see (L4). Returns
  # `%{within: [link], existing: %{ref => [link]}, dropped: n}`: links between claims of this
  # import wait in the job; links to claims already in the network travel as the proposal's
  # `pending_links`. Anything that goes wrong is no links at all (IN14), with `failed` saying why.
  @links_timeout :timer.seconds(60)
  @none %{within: [], existing: %{}, dropped: 0, failed: nil}
  @targets_per_claim 8
  @max_targets 40

  # A proposal that updates a claim is absorbed into it when approved, so a link to or from it
  # would never be created: it is neither suggested nor offered as a target.
  def ask_links(d, job, pending),
    do: links_for(d, job, Enum.reject(pending, &(&1.reconciliation == :updates)))

  # A `pre_extracted` import brings its own links: no model, no switch (L10, IN17).
  defp links_for(_d, %{mode: :pre_extracted}, pending), do: client_links(pending)

  defp links_for(d, job, pending) do
    mode = d.config[:suggest_links]

    if mode in [:document, :network] do
      targets = if mode == :network, do: link_targets(d, job, pending), else: []

      if length(pending) >= 2 or targets != [],
        do: ask_model_for_links(d, pending, targets),
        else: @none
    else
      @none
    end
  rescue
    e -> %{@none | failed: Exception.message(e)}
  catch
    kind, reason -> %{@none | failed: inspect({kind, reason})}
  end

  defp client_links(pending) do
    by_position = Map.new(pending, &{&1.c[:idx], &1})

    Enum.reduce(pending, @none, fn p, acc ->
      Enum.reduce(p.c[:links] || [], acc, &client_link(&1, p, by_position, &2))
    end)
  end

  defp client_link(%{to: to} = l, p, by_position, acc) when is_integer(to) do
    case by_position[to] do
      nil ->
        %{acc | dropped: acc.dropped + 1}

      q ->
        link = %{
          from: Repeats.ref(p),
          to: Repeats.ref(q),
          type: link_type(l.type),
          reason: l[:reason]
        }

        %{acc | within: acc.within ++ [link]}
    end
  end

  defp client_link(%{to: to} = l, p, _by_position, acc) when is_binary(to) do
    link = %{to: to, type: link_type(l.type), reason: l[:reason]}
    update_in(acc.existing[Repeats.ref(p)], &((&1 || []) ++ [link]))
  end

  defp link_type(type) when is_atom(type), do: type
  defp link_type(type) when is_binary(type), do: String.to_existing_atom(type)

  defp ask_model_for_links(d, pending, targets) do
    claims = Enum.map(pending, &%{id: Repeats.ref(&1), text: &1.c.text})
    named = targets |> Enum.with_index() |> Enum.map(fn {t, i} -> {"t#{i}", t} end)
    offered = Enum.map(named, fn {id, t} -> %{id: id, text: t.text} end)

    case AskLlm.ask(d, SuggestLinks, %{claims: claims, targets: offered}) do
      by_claim when is_map(by_claim) ->
        keep_links(d, by_claim, Map.new(named, fn {id, t} -> {id, t.id} end))

      _ ->
        %{@none | failed: "the model gave no usable answer"}
    end
  end

  # Active claims of the areas the importer can see that mean something like what is proposed:
  # the nearest few of each claim, with nothing the importer cannot see (VI1).
  defp link_targets(d, job, pending) do
    actor = Context.resolve!(d, job.actor)

    areas =
      for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

    pending
    |> Enum.flat_map(&nearest_visible(d, actor, areas, &1))
    |> Enum.uniq_by(& &1.id)
    |> Enum.take(@max_targets)
  end

  defp nearest_visible(_d, _actor, [], _p), do: []

  defp nearest_visible(d, actor, areas, p) do
    hits =
      d.vectors.nearest(d.scope, p.vector, @targets_per_claim, %{areas: areas, kinds: [:claim]})

    claims = d.claims.get_many(d.scope, Enum.map(hits, & &1.id)) |> Map.new(&{&1.id, &1})

    # Only what means something like the claim: the nearest few of an unrelated network are noise.
    for hit <- hits,
        hit.score >= d.config.weak_threshold,
        c = claims[hit.id],
        c.kind == :claim and c.state == :active and Context.can_see?(d, actor, c),
        do: %{id: c.id, text: c.text}
  end

  defp keep_links(d, by_claim, targets) do
    threshold = d.config.link_threshold
    max = d.config.max_links_per_claim

    Enum.reduce(by_claim, @none, fn {from, found}, acc ->
      likely = Enum.filter(found, &(&1.confidence >= threshold))

      top = Enum.take(likely, max)
      acc = %{acc | dropped: acc.dropped + length(found) - length(top)}
      Enum.reduce(top, acc, &place(&1, from, targets, &2))
    end)
  end

  defp place(%{to: to} = link, from, targets, acc) do
    case targets[to] do
      nil -> %{acc | within: acc.within ++ [Map.put(link, :from, from)]}
      id -> update_in(acc.existing[from], &((&1 || []) ++ [%{link | to: id}]))
    end
  end

  def await_links(task) do
    case Task.yield(task, @links_timeout) || Task.shutdown(task) do
      {:ok, result} -> result
      _ -> %{@none | failed: "the call did not answer in time"}
    end
  end
end
