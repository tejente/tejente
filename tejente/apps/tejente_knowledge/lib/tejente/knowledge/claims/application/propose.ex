defmodule Tejente.Knowledge.Claims.Application.Propose do
  @moduledoc """
  propose: create, change or annotate a claim (ADR-005/025). The area's write policy decides whether it is
  published directly (open areas) or queued for the owner.

  `cmd` (snake_case): `request_id`, `type` (`:new | :change |
  :note | :translation | :pointer`), `area`, `text`, `source` (`location`, `mode`,
  `excerpt`, `official`, `file: %{content, name, media_type}`), and optional
  `claim_type`, `about`, `pointer`, `scope`, `context`, `tags`, `valid_until`,
  `visibility`, `resolves_gap`, `dry_run`.

  `opts` are internal options used by `ingest` (ADR-015), not part of the tool:
  `force_review`, `silent`, `origin`, `vector`, `vault_ref`, `document` (`{id, version}`),
  `document_fingerprint`, `effective_date`, `pending_links`, `import`.

  Returns `{:ok, result}` with `status` `:published | :queued | :dry_run_ok |
  :rejected`, or `{:error, %DomainError{}}`. `possible_duplicate` names an active
  claim of the area above `duplicate_threshold`; a dry run also lists `similar`,
  up to three active, suspect or disputed claims above `similar_threshold`
  (`id`, `text`, `state`, `score`), and omits it when there is none (ADR-042).

  `suggested_pointers` (also on a dry run; omitted when there is none) are the pointers that fit the text:
  see `Tejente.Knowledge.Pointers.Application.Suggestions` (ADR-064). Nothing is linked.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Pointers.Application.Suggestions
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, Deps, Publish, VaultStore}
  alias Tejente.Knowledge.Shared.Domain.TargetKind

  @kind %{new: :claim, pointer: :claim, change: :change, note: :note, translation: :translation}
  @slug ~r/^[a-z0-9][a-z0-9-]*$/
  @standing [:active, :suspect, :disputed]
  @max_similar 3

  @spec run(Deps.t(), String.t(), map(), map()) ::
          {:ok, map()} | {:error, Tejente.Knowledge.Shared.Domain.DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> propose(d, actor_id, cmd, opts) end)

  defp propose(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("propose", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> propose_new(d, actor_id, cmd, opts, key)
      previous -> previous
    end
  end

  defp propose_new(d, actor_id, cmd, opts, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = if Context.can_see_area?(d, actor, cmd.area), do: d.areas.get(d.scope, cmd.area)
    if area, do: Context.writable_area!(d, area)

    violations =
      cond do
        is_nil(area) ->
          [%{code: :area_not_found, message: "Area #{cmd.area} not found"}]

        # RP15: a reader does not propose
        not Context.level?(d, actor, area.id, :propose) ->
          [Context.below(actor, area.id, :propose)]

        true ->
          validate(d, actor, area, cmd)
      end

    if violations != [] do
      rejected = %{status: :rejected, violations: violations}
      :ok = d.idempotency.save(d.scope, key, rejected)
      rejected
    else
      vector = opts[:vector] || hd(Context.embed!(d, [cmd.text], :document))
      alike = alike_claims(d, actor, area.id, vector, cmd[:about])
      possible_duplicate = find_duplicate(d, alike)

      result =
        if cmd[:dry_run],
          do: dry_run(d, alike, possible_duplicate),
          else: write(d, actor, area, cmd, opts, key, vector, possible_duplicate)

      suggest_pointers(d, actor, vector, result, opts)
    end
  end

  # Added to the answer only: not part of the stored result, which outlives a pointer (and its purge), so
  # repeating a `request_id` answers without them. An import does not suggest (IN13 suggests its links).
  defp suggest_pointers(_d, _actor, _vector, %{status: :rejected} = result, _opts), do: result
  defp suggest_pointers(_d, _actor, _vector, result, %{import: _}), do: result

  defp suggest_pointers(d, actor, vector, result, _opts) do
    case Suggestions.for_vector(d, actor, vector) do
      [] -> result
      suggested -> Map.put(result, :suggested_pointers, suggested)
    end
  end

  defp write(d, actor, area, cmd, opts, key, vector, possible_duplicate) do
    # the area's policy and the matrix compose, the more restrictive wins: publishing directly takes `write`
    publish_now =
      area.policy.level == :open and !opts[:force_review] and
        Context.level?(d, actor, area.id, :write)

    w = %{area: area, cmd: cmd, opts: opts, key: key}
    p = %{publish_now: publish_now, vector: vector, possible_duplicate: possible_duplicate}

    # Outside the transaction: the vault is content-addressed, so a retry is harmless.
    VaultStore.keep(
      fn -> source_with_options(build_source(d, area, cmd), opts) end,
      &commit(d, actor, w, &1, p)
    )
  end

  defp commit(d, actor, %{area: area, cmd: cmd, opts: opts} = w, source, p) do
    candidate = candidate_with_options(build_candidate(d, actor, area, cmd, source), opts)
    ctx = Context.new(d, actor)
    # The gap may live in another area: its writers must be locked out too (ADR-017).
    gap_area = gap_area(d, cmd)

    lock = if stored_ref(opts, source), do: VaultStore.lock()

    roots = if p.publish_now and cmd.type == :change, do: cmd.about

    read = fn ->
      {linked, areas} = if p.publish_now, do: Publish.link_scope(d, candidate), else: {[], []}
      {List.wrap(roots) ++ linked, Enum.reject([gap_area, lock], &is_nil/1) ++ areas}
    end

    Cascade.with_lock_reading(d, area.id, read, fn tx, locked ->
      record_kept(ctx, tx, Map.put(w, :locked, locked), candidate, source, p)
    end)
  end

  # Inside the transaction: the gap is looked at again, and the content asked for, before anything is written.
  defp record_kept(%Context{deps: d} = ctx, tx, %{cmd: cmd} = w, candidate, source, p) do
    gap = if cmd[:resolves_gap], do: d.gaps.get(tx, cmd.resolves_gap)

    # A predicted gap is a question nobody answered: a document that answers it promotes it
    # on the way to review, as `report_gap` does when someone asks it (ADR-036/039).
    if gap && gap.state not in [:open, :predicted] do
      rejected = %{status: :rejected, violations: [not_open(gap.id)]}
      :ok = d.idempotency.save(tx, w.key, rejected)
      rejected
    else
      VaultStore.if_kept(d, stored_ref(w.opts, source), fn ->
        record(ctx, tx, Map.put(w, :gap, gap), candidate, source, p)
      end)
    end
  end

  # What this call stored; a `vault_ref` of the options is already held by what gives it (an import).
  defp stored_ref(opts, source), do: if(!opts[:vault_ref], do: source.vault_ref)

  defp record(%Context{deps: d} = ctx, tx, w, candidate, source, p) do
    :ok = d.claims.save(tx, candidate)

    if source[:vault_ref] && !w.opts[:vault_ref],
      do:
        Context.emit(ctx, tx, "SourceCaptured", "claim:#{candidate.id}", w.area.id, %{
          vault: source.vault_ref
        })

    if w.gap do
      promoted = w.gap.state == :predicted

      gap = %{
        w.gap
        | kind: if(promoted, do: :real, else: w.gap.kind),
          state: :proposed,
          proposal: candidate.id
      }

      :ok = d.gaps.save(tx, gap)

      if promoted,
        do:
          Context.emit(ctx, tx, "GapPromoted", "gap:#{gap.id}", gap.area, %{
            proposal: candidate.id
          })

      Context.emit(ctx, tx, "GapProposed", "gap:#{w.gap.id}", w.gap.area, %{
        proposal: candidate.id
      })
    end

    res =
      if p.publish_now do
        {published, _report} =
          Publish.publish_candidate(ctx, tx, candidate, w.area, w.locked, %{vector: p.vector})

        Context.compact(%{
          status: :published,
          claim_id: published.id,
          possible_duplicate: p.possible_duplicate
        })
      else
        ev =
          Context.emit(
            ctx,
            tx,
            "ProposalCreated",
            "claim:#{candidate.id}",
            w.area.id,
            Context.with_via(ctx.deps, %{
              type: w.cmd.type,
              about: w.cmd[:about],
              possible_duplicate: p.possible_duplicate
            })
          )

        unless w.opts[:silent],
          do:
            Context.notify(
              ctx,
              tx,
              w.area.owner,
              ev,
              "New #{w.cmd.type} proposal to review in #{w.area.id}: #{candidate.id}"
            )

        Context.compact(%{
          status: :queued,
          claim_id: candidate.id,
          queued_for: w.area.owner,
          possible_duplicate: p.possible_duplicate
        })
      end

    :ok = d.idempotency.save(tx, w.key, res)
    res
  end

  defp source_with_options(source, opts) do
    source
    |> merge_if(opts[:vault_ref], %{vault_ref: opts[:vault_ref], mode: :hybrid})
    |> merge_if(opts[:document_fingerprint], %{document_fingerprint: opts[:document_fingerprint]})
    |> document_source(opts[:document])
  end

  # The claim was taken from a document in custody: `history openSource` follows its rules.
  defp document_source(source, nil), do: source

  defp document_source(source, {id, version}),
    do: Map.merge(source, %{document_id: id, document_version: version})

  defp candidate_with_options(candidate, opts) do
    candidate
    |> merge_if(opts[:origin], %{origin: opts[:origin]})
    |> merge_if(opts[:effective_date], %{effective_date: opts[:effective_date]})
    |> merge_if(opts[:pending_links] not in [nil, []], %{pending_links: opts[:pending_links]})
    |> merge_if(opts[:import], %{import: opts[:import]})
  end

  defp merge_if(map, condition, fields), do: if(condition, do: Map.merge(map, fields), else: map)

  defp gap_area(d, %{resolves_gap: gap_id}) when is_binary(gap_id),
    do: (d.gaps.get(d.scope, gap_id) || %{area: nil}).area

  defp gap_area(_d, _cmd), do: nil

  defp not_open(gap), do: %{code: :invalid_gap, message: "Gap #{gap} is not open"}

  defp validate(d, actor, area, cmd) do
    [
      basic_violations(cmd),
      policy_violations(d, area, cmd),
      pointer_violations(d, cmd),
      about_violations(d, actor, area, cmd),
      gap_violations(d, actor, cmd)
    ]
    |> Enum.concat()
    |> Enum.reject(&is_nil/1)
    |> Enum.map(fn {code, message} -> %{code: code, message: message} end)
  end

  defp basic_violations(cmd) do
    [
      if(not Map.has_key?(@kind, cmd[:type]),
        do: {:invalid_type, "Unknown proposal type: #{cmd[:type]}"}
      ),
      if(blank?(cmd[:text]), do: {:text_required, "Text is required"})
    ] ++
      for(
        t <- cmd[:tags] || [],
        not Regex.match?(@slug, t),
        do: {:invalid_tag, ~s(Tag "#{t}" must be a lowercase slug)}
      ) ++
      [
        if(blank?(get_in(cmd, [:source, :location])),
          do: {:source_required, "Every claim needs a source location"}
        )
      ]
  end

  defp blank?(text), do: String.trim(text || "") == ""

  defp policy_violations(d, area, cmd) do
    policy = area.policy

    for(
      field <- policy.required_fields,
      missing?(cmd, field),
      do: {:field_required, ~s(Area #{area.id} requires "#{field}")}
    ) ++
      [official_violation(area, cmd), validity_violation(d, cmd)] ++
      for f <-
            d.forbidden.detect(
              "#{cmd[:text]}\n#{get_in(cmd, [:source, :excerpt]) || ""}",
              policy.forbidden_data
            ),
          do: {:forbidden_data, ~s|Forbidden data (#{f.rule}): "#{f.match}"|}
  end

  defp official_violation(area, cmd) do
    needs_official = area.policy.level == :protected || area.policy.official_source

    if needs_official && !get_in(cmd, [:source, :official]),
      do: {:official_source_required, "Area #{area.id} requires an official source"}
  end

  defp validity_violation(d, cmd) do
    if cmd[:valid_until] && DateTime.compare(cmd.valid_until, Context.now(d)) != :gt,
      do: {:invalid_validity, "validUntil must be in the future"}
  end

  @pointer_deprecated ~s|The claim type "pointer" is no longer proposed: use the pointer tool (action create) to point | <>
                        "at where the live data is, then link it to the claim with action link"

  # PT26: no new claim of type pointer. The old ones keep answering and are changed as before until migrated.
  defp pointer_violations(d, %{type: type} = cmd) do
    new_pointer? =
      type == :pointer or
        (cmd[:claim_type] == :pointer and not pointer_claim?(d, cmd[:about]))

    cond do
      new_pointer? -> [{:pointer_deprecated, @pointer_deprecated}]
      cmd[:pointer] -> [{:pointer_not_allowed, @pointer_deprecated}]
      true -> []
    end
  end

  defp pointer_claim?(_d, nil), do: false
  defp pointer_claim?(d, id), do: match?(%{type: :pointer}, d.claims.get(d.scope, id))

  # Required fields are named in camelCase, as the command is documented.
  defp missing?(cmd, field) do
    name = Macro.underscore(field)
    Enum.find_value(cmd, fn {k, v} -> if Atom.to_string(k) == name, do: v end) == nil
  end

  defp about_violations(d, actor, area, cmd) do
    needs_about = cmd[:type] in [:change, :note, :translation]

    cond do
      needs_about and !cmd[:about] ->
        [{:about_required, ~s(A #{cmd.type} needs "about")}]

      !needs_about and cmd[:about] ->
        [{:about_not_allowed, ~s(A #{cmd.type} proposal does not take "about")}]

      needs_about ->
        target_violations(d, actor, area, cmd, d.claims.get(d.scope, cmd.about))

      true ->
        []
    end
  end

  defp target_violations(d, actor, area, cmd, target) do
    cond do
      !target or !Context.can_see?(d, actor, target) ->
        [{:about_not_found, "Claim #{cmd.about} not found"}]

      cmd.type == :change ->
        change_violations(area, target)

      true ->
        []
    end
  end

  defp change_violations(area, target) do
    [
      if(target.area != area.id,
        do: {:area_mismatch, "A change must target a claim of area #{area.id}"}
      ),
      if(target.state not in [:active, :suspect, :expired],
        do: {:invalid_target, "Cannot change a #{target.state} claim"}
      )
    ]
  end

  defp gap_violations(d, actor, %{resolves_gap: gap_id}) when is_binary(gap_id) do
    gap = d.gaps.get(d.scope, gap_id)
    # A predicted gap may have no area yet (ADR-039): `hidden` must stay a boolean.
    hidden = !!(gap && gap.area && !Context.can_see_area?(d, actor, gap.area))

    if !gap or hidden or gap.state not in [:open, :predicted],
      do: [{:invalid_gap, "Gap #{gap_id} is not open"}],
      else: []
  end

  defp gap_violations(_d, _actor, _cmd), do: []

  # The claims of the area closest to the text, closest first, that still stand: the one being
  # changed is not a duplicate of its own change.
  defp alike_claims(d, actor, area, vector, about) do
    hits = d.vectors.nearest(d.scope, vector, 5, %{areas: [area], kinds: [:claim]})
    claims = d.claims.get_many(d.scope, Enum.map(hits, & &1.id)) |> Map.new(&{&1.id, &1})

    for hit <- hits,
        c = claims[hit.id],
        c != nil and c.kind == :claim and c.state in @standing and c.id != about,
        Context.can_see?(d, actor, c),
        do: {c, hit.score}
  end

  defp find_duplicate(d, alike) do
    Enum.find_value(alike, fn {c, score} ->
      if c.state == :active and score >= d.config.duplicate_threshold,
        do: %{id: c.id, score: score}
    end)
  end

  # A dry run also shows what is merely alike, so the author can change it instead (ADR-042).
  defp dry_run(d, alike, possible_duplicate) do
    similar =
      for {c, score} <- alike, score >= d.config.similar_threshold do
        %{id: c.id, text: c.text, state: c.state, score: score}
      end

    Context.compact(%{
      status: :dry_run_ok,
      possible_duplicate: possible_duplicate,
      similar: if(similar != [], do: Enum.take(similar, @max_similar))
    })
  end

  defp build_source(d, area, cmd) do
    s = cmd.source
    mode = s[:mode] || if(s[:file] || s[:excerpt], do: :hybrid, else: :reference)

    {vault_ref, file_fingerprint} =
      if s[:file] && mode != :reference do
        put =
          VaultStore.put!(d, s.file.content, %{
            name: s.file.name,
            media_type: s.file.media_type,
            area: area.id,
            visibility: cmd[:visibility] || area.policy.default_visibility
          })

        {put.ref, put.fingerprint}
      else
        {nil, nil}
      end

    %{
      mode: mode,
      location: s.location,
      excerpt: s[:excerpt],
      excerpt_fingerprint:
        if(s[:excerpt],
          do: TargetKind.fingerprint(s.excerpt),
          else: file_fingerprint || TargetKind.fingerprint(s.location)
        ),
      captured_at: Context.now(d),
      vault_ref: vault_ref,
      official: s[:official]
    }
  end

  # A change says only what changes: what it leaves out stays as in the claim (ADR-052).
  defp type_and_scope(d, %{type: :change} = cmd) do
    claim = d.claims.get(d.scope, cmd.about)
    {cmd[:claim_type] || claim.type, cmd[:scope] || claim.scope}
  end

  defp type_and_scope(_d, cmd) do
    type = if cmd.type == :pointer, do: :pointer, else: cmd[:claim_type] || :fact
    {type, cmd[:scope] || %{}}
  end

  defp build_candidate(d, actor, area, cmd, source) do
    now = Context.now(d)
    {type, scope} = type_and_scope(d, cmd)

    %Claim{
      id: Context.next_id(d, "claim"),
      version: 1,
      text: String.trim(cmd.text),
      type: type,
      kind: @kind[cmd.type],
      about: cmd[:about],
      pointer: cmd[:pointer],
      area: area.id,
      context: cmd[:context] || [],
      scope: scope,
      tags: if(cmd[:tags] not in [nil, []], do: Enum.uniq(cmd.tags)),
      owner: area.owner,
      source: source,
      valid_from: now,
      valid_until: cmd[:valid_until],
      state: :proposed,
      suspicion_causes: [],
      visibility: cmd[:visibility] || area.policy.default_visibility,
      author: actor.id,
      origin: :manual
    }
  end
end
