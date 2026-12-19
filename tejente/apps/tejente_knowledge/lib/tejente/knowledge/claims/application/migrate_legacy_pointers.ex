defmodule Tejente.Knowledge.Claims.Application.MigrateLegacyPointers do
  @moduledoc """
  The old pointer claims (type `pointer`, ADR-040) to the pointers of ADR-061 (PT28, ADR-062; plan
  `2026-12-17-pointers.md` §9). Explicit, run by an operator, and idempotent. Each run moves every **active**
  pointer claim one step, as far as the approvals of the owner allow:

  1. No pointer for it yet: the type `sistema` in its area if it is not declared, the entity «Tejente MCP» if
     there is none, and a **proposed** pointer to it with the instructions read from `system`, `locator` and the
     text. The owner approves it with `decide`.
  2. The pointer is waiting: nothing to do. Rejected or retired: nothing is made again; it is reported.
  3. The pointer is active: a **proposed** `fact` claim with the same text, source and questions, linked to the
     pointer; and the old claim is archived with the reason «migrada». The owner approves the fact.

  A pointer is seen by whoever sees its area and destination, so **nothing of the text of a claim is copied into
  it**: its name and description come from the tool and the `locator`. A claim whose visibility is narrower than
  the default of its area is not migrated at all (not even `system` or `locator` are copied): it is reported
  `:failed`, stays as it is and is migrated by hand. Old claims that are not active (proposed, suspect, disputed
  or expired) are not touched and are listed as `:skipped`.

  What a run already made is remembered in the history of the pointer (`migrated`, `migrated_claim`), so another
  run makes nothing twice. It acts as the owner of each area (or `actor`, when given) with the ordinary use cases,
  so every rule of the area applies.

  `cmd`: `dry_run` (report what would be done and write nothing) and `actor` (optional).
  Returns `{:ok, %{dry_run, claims: [%{claim_id, area, status, actions, pointer_id, fact_id, detail}]}}` with
  `status` `:proposed_pointer`, `:waiting_pointer`, `:migrated`, `:pointer_rejected`, `:pointer_retired`,
  `:skipped` or `:failed` (both with `detail`); `actions` are the ones done, or the ones that would be.
  """
  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Pointers.Application.Link
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Pointers.Application.Support, as: PointerSupport
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @type_name "sistema"
  @entity_name "Tejente MCP"
  @reason "migrada"
  @not_active [:proposed, :suspect, :disputed, :expired]

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, cmd \\ %{}), do: Context.run(fn -> migrate(d, cmd) end)

  defp migrate(d, cmd) do
    dry? = cmd[:dry_run] == true

    {legacy, others} =
      d.claims.list(d.scope, %{states: [:active | @not_active]})
      |> Enum.filter(&(&1.kind == :claim and &1.type == :pointer))
      |> Enum.sort_by(& &1.id)
      |> Enum.split_with(&(&1.state == :active))

    # what an earlier claim of this run makes, so a dry run does not announce it twice
    {reports, _made} =
      Enum.map_reduce(legacy, MapSet.new(), fn claim, made ->
        one(%{d: d, dry?: dry?, actor: cmd[:actor]}, claim, made)
      end)

    %{dry_run: dry?, claims: reports ++ Enum.map(others, &skipped/1)}
  end

  defp skipped(claim) do
    %{
      claim_id: claim.id,
      area: claim.area,
      actions: [],
      status: :skipped,
      detail: "the claim is #{claim.state}: only an active one is migrated"
    }
  end

  defp one(run, claim, made) do
    report = %{claim_id: claim.id, area: claim.area, actions: []}

    try do
      :ok = shareable!(run.d, claim)
      actor = actor!(run, claim.area)

      case migrated_pointer(run.d, claim.id) do
        nil ->
          point(run, actor, claim, report, made)

        %Pointer{state: :active} = pointer ->
          {replace(run, actor, claim, pointer, report), made}

        %Pointer{} = pointer ->
          status = waiting_status(pointer.state)
          {Map.merge(report, %{status: status, pointer_id: pointer.id}), made}
      end
    rescue
      e in DomainError -> {Map.merge(report, %{status: :failed, detail: e.message}), made}
    end
  end

  # A pointer would show where the data is to whoever sees the area: fewer may see this claim.
  defp shareable!(d, claim) do
    default = Context.must_area(d, claim.area).policy.default_visibility

    if claim.visibility in ["public", default],
      do: :ok,
      else:
        Context.fail!(
          :restricted_claim,
          ~s|The claim is restricted to "#{claim.visibility}", narrower than area #{claim.area} ("#{default}"): | <>
            "a pointer there would be seen by more people. Migrate it by hand"
        )
  end

  defp waiting_status(:proposed), do: :waiting_pointer
  defp waiting_status(:rejected), do: :pointer_rejected
  defp waiting_status(:retired), do: :pointer_retired

  # ── step 1: the type, the entity and the proposed pointer ──────────────────────────────────

  defp point(%{d: d} = run, actor, claim, report, made) do
    :ok = readable!(claim.pointer || %{})
    entity = find_entity(d, actor)
    steps = steps(d, claim.area, entity, made)
    made = made |> MapSet.put(:entity) |> MapSet.put({:type, claim.area})

    report =
      Map.merge(report, %{status: :proposed_pointer, actions: steps ++ [:propose_pointer]})

    if run.dry? do
      {report, made}
    else
      {Map.put(report, :pointer_id, apply_steps(d, actor, claim, entity, steps)), made}
    end
  end

  defp readable!(pointer) do
    if blank?(pointer[:system]) or blank?(pointer[:locator]),
      do: Context.fail!(:invalid_input, "The claim has no system and locator to read"),
      else: :ok
  end

  # What has to exist before the pointer. A dry run remembers in `made` what an earlier claim would create.
  defp steps(d, area, entity, made) do
    cond do
      entity != nil or :entity in made -> []
      type_missing?(d, area, made) -> [:declare_type, :create_entity]
      true -> [:create_entity]
    end
  end

  defp type_missing?(d, area, made) do
    case d.entities.get_type(d.scope, area, @type_name) do
      nil ->
        {:type, area} not in made

      %{kind: :system} ->
        false

      _ ->
        Context.fail!(
          :invalid_input,
          ~s|Type "#{@type_name}" of area #{area} is not a system: declare it or create «#{@entity_name}» by hand|
        )
    end
  end

  defp apply_steps(d, actor, claim, entity, steps) do
    if :declare_type in steps, do: declare_type!(d, actor, claim.area)
    entity_id = if entity, do: entity.id, else: create_entity!(d, actor, claim.area)
    pointer_id = propose_pointer!(d, actor, claim, entity_id)
    :ok = mark(d, actor, pointer_id, :migrated, %{claim: claim.id})
    pointer_id
  end

  defp find_entity(d, actor) do
    areas =
      for area <- d.areas.tree(d.scope, nil),
          Context.can_see_area?(d, actor, area.id),
          do: area.id

    wanted = Entity.fold(@entity_name)

    d.entities.list(d.scope, %{areas: areas})
    |> Enum.find(
      &(&1.kind == :system and not Entity.merged?(&1) and Entity.fold(&1.name) == wanted)
    )
  end

  defp declare_type!(d, actor, area) do
    unwrap!(
      DeclareType.run(d, actor.id, %{
        request_id: request(d, "type:#{area}"),
        area: area,
        name: @type_name,
        kind: :system,
        description: "Systems that keep live data"
      })
    )
  end

  defp create_entity!(d, actor, area) do
    unwrap!(
      Create.run(d, actor.id, %{
        request_id: request(d, "entity:#{area}"),
        area: area,
        type: @type_name,
        name: @entity_name
      })
    ).entity_id
  end

  defp propose_pointer!(d, actor, claim, entity_id) do
    %{system: system, locator: locator} = claim.pointer
    {tool, params} = tool_of(locator)

    unwrap!(
      ProposePointer.run(d, actor.id, %{
        request_id: "migrate_pointers:pointer:#{claim.id}",
        area: claim.area,
        name: String.slice("#{@entity_name}: #{locator}", 0, Pointer.max_name()),
        description: description(tool, locator),
        destination: entity_id,
        mcp: %{name: system},
        tool: tool,
        params: params,
        locator: locator
      })
    ).pointer_id
  end

  # From the tool and the locator only, never from the text of the claim.
  defp description(tool, locator),
    do:
      String.slice(
        "Live data read with the tool #{tool} (#{locator}).",
        0,
        Pointer.max_description()
      )

  # `manage_areas action list` is the tool `manage_areas` with `action=list`.
  defp tool_of(locator) do
    case String.split(locator) do
      [tool, "action", action | _] -> {tool, %{"action" => action}}
      [tool | _] -> {tool, %{}}
    end
  end

  # ── step 3: the fact with its link, and the old claim away ─────────────────────────────────

  defp replace(%{d: d} = run, actor, claim, pointer, report) do
    # linking is the owner's (PT17): said before anything is proposed
    :ok = PointerSupport.owner!(d, actor, pointer.area, "links its pointers")
    fact_id = migrated_fact(pointer, claim.id)
    actions = if(fact_id, do: [], else: [:propose_fact, :link]) ++ [:archive]

    report =
      Map.merge(report, %{status: :migrated, actions: actions, pointer_id: pointer.id})

    if run.dry? do
      report
    else
      fact_id = fact_id || propose_fact!(d, actor, claim, pointer)
      archive!(d, actor, claim)
      Map.put(report, :fact_id, fact_id)
    end
  end

  defp propose_fact!(d, actor, claim, pointer) do
    cmd = fact_command(d, claim)
    opts = fact_options(claim)

    # A refused proposal is remembered under its request id, so it is tried on the side first: once the area
    # takes it, a later run can propose it.
    check =
      unwrap!(
        Propose.run(
          d,
          actor.id,
          Map.merge(cmd, %{request_id: request(d, "check:#{claim.id}"), dry_run: true}),
          opts
        )
      )

    accepted!(check)

    result =
      unwrap!(
        Propose.run(
          d,
          actor.id,
          Map.put(cmd, :request_id, "migrate_pointers:fact:#{claim.id}"),
          opts
        )
      )

    accepted!(result)
    fact_id = result.claim_id
    :ok = carry_questions(d, claim, fact_id)

    unwrap!(
      Link.run(d, actor.id, %{
        request_id: request(d, "link:#{claim.id}"),
        id: pointer.id,
        target: fact_id,
        use_note: use_note(claim)
      })
    )

    :ok = mark(d, actor, pointer.id, :migrated_claim, %{claim: claim.id, fact: fact_id})
    fact_id
  end

  defp accepted!(%{status: :rejected, violations: violations}),
    do: Context.fail!(:rejected, Enum.map_join(violations, "; ", & &1.message))

  defp accepted!(_result), do: :ok

  defp fact_command(d, claim) do
    source = claim.source

    %{
      type: :new,
      claim_type: :fact,
      area: claim.area,
      text: claim.text,
      source:
        Context.compact(%{
          location: source.location,
          excerpt: source[:excerpt],
          official: source[:official],
          mode: source[:mode]
        }),
      scope: claim.scope,
      context: claim.context,
      tags: claim.tags,
      visibility: claim.visibility
    }
    |> Context.compact()
    |> put_validity(d, claim.valid_until)
  end

  # An expiry that already passed is not carried: the area gives its own.
  defp put_validity(cmd, _d, nil), do: cmd

  defp put_validity(cmd, d, until) do
    if DateTime.compare(until, Context.now(d)) == :gt,
      do: Map.put(cmd, :valid_until, until),
      else: cmd
  end

  defp fact_options(%{source: source}) do
    document =
      if source[:document_id], do: {source.document_id, source[:document_version]}

    Context.compact(%{force_review: true, vault_ref: source[:vault_ref], document: document})
  end

  defp carry_questions(d, claim, fact_id) do
    questions =
      (claim.import && claim.import[:questions]) ||
        d.questions.get(d.scope, claim.id, claim.version)

    if questions in [nil, []],
      do: :ok,
      else: d.questions.save(d.scope, fact_id, 1, questions)
  end

  defp use_note(claim) do
    String.slice(
      "Read there the current values this claim is about (#{claim.pointer.locator}).",
      0,
      1000
    )
  end

  defp archive!(d, actor, claim) do
    %{results: [result]} =
      unwrap!(
        Decide.run(d, actor.id, %{
          request_id: request(d, "archive:#{claim.id}"),
          ids: [claim.id],
          action: :archive,
          reason: @reason
        })
      )

    if not result.ok, do: Context.fail!(result.error.code, result.error.message)
    :ok
  end

  # ── what earlier runs made ─────────────────────────────────────────────────────────────────

  defp migrated_pointer(d, claim_id) do
    d.pointers.list(d.scope, %{})
    |> Enum.find(fn pointer ->
      Enum.any?(pointer.history, &(&1.kind == :migrated and &1.detail.claim == claim_id))
    end)
  end

  defp migrated_fact(pointer, claim_id) do
    Enum.find_value(pointer.history, fn entry ->
      if entry.kind == :migrated_claim and entry.detail.claim == claim_id, do: entry.detail.fact
    end)
  end

  defp mark(d, actor, pointer_id, kind, detail) do
    pointer = d.pointers.get(d.scope, pointer_id)

    d.uow.in_area(d.scope, pointer.area, fn tx ->
      current = d.pointers.get(tx, pointer_id)
      marked? = Enum.any?(current.history, &(&1.kind == kind and &1.detail == detail))

      if not marked? do
        by = %{by: actor.id, at: Context.now(d)}
        :ok = d.pointers.save(tx, Pointer.record(current, kind, detail, by))
      end

      :ok
    end)
  end

  # ── shared ─────────────────────────────────────────────────────────────────────────────────

  # The owner of the area, or a member who holds the owner's role (people first); `actor` overrides it.
  defp actor!(%{d: d, actor: given}, _area) when is_binary(given), do: Context.resolve!(d, given)

  defp actor!(%{d: d}, area_id) do
    owner = Context.must_area(d, area_id).owner
    actors = Enum.sort_by(d.access.actors(d.scope), &{&1.kind != :person, &1.id})

    found =
      Enum.find(actors, &(&1.id == owner)) || Enum.find(actors, &(owner in (&1.roles || [])))

    if found,
      do: Context.resolve!(d, found.id),
      else:
        Context.fail!(
          :unknown_actor,
          "No member of the network is the owner (#{owner}) of area #{area_id}: pass an actor"
        )
  end

  # a fresh id for what is safe to repeat: the run looks first at what there is
  defp request(d, what), do: "migrate_pointers:#{what}:#{Context.next_id(d, "req")}"

  defp unwrap!({:ok, result}), do: result
  defp unwrap!({:error, %DomainError{} = error}), do: raise(error)

  defp blank?(text), do: String.trim(to_string(text || "")) == ""
end
