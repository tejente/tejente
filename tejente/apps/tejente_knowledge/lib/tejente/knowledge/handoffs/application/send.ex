defmodule Tejente.Knowledge.Handoffs.Application.Send do
  @moduledoc """
  HO1, HO3: `cmd`: `request_id`, `to` (actor id or role), `text`, `agent` (`%{id, name}`, already
  resolved by the edge), `expires_in_days` and exactly one of `claim_id`, `document_id`,
  `gap_id`, `work_id`, `skill_id`, `area`; optionally `supersedes`, the id of one of the actor's own handoffs
  that this one replaces (HO10, HO13). Without it, the answer lists in `pending_on_same_anchor` the ones that
  could have been replaced (HO14). `opts`: `key`, `key_id` and, for a role, `members` (its actor ids);
  `still`, a `(tx -> boolean)` read under the lock of the area: when what the text says is no longer so, nothing
  is sent (`conflict`).
  """
  alias Tejente.Knowledge.Handoffs.Application.Support
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Routing}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @supersede_hint "You already have handoffs on this waiting to be acknowledged. Before sending another " <>
                    "one about the same thing, replace the earlier one: send it with supersedes: <handoffId>."

  @default_days 14
  @max_days 90
  @anchors [
    claim_id: :claim,
    document_id: :document,
    gap_id: :gap,
    work_id: :work,
    skill_id: :skill,
    area: :area
  ]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}) do
    if actor_id == Support.system_id(),
      do: {:error, DomainError.new(:forbidden, "Only the network sends as the system")},
      else: Context.run(fn -> send_once(d, {:member, actor_id}, cmd, opts) end)
  end

  @doc """
  SK32: sends as the network itself, the way the update notices of a skill go out: the handoff says it comes
  from the network, not from a person, and it counts against nobody's hour (HO7). It is the only way past the
  limit: `run/4` always refuses `system` as an actor and always counts. Everything else is as `run/4`.
  """
  @spec run_as_system(Deps.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run_as_system(%Deps{} = d, cmd, opts \\ %{}),
    do: Context.run(fn -> send_once(d, :system, cmd, opts) end)

  defp send_once(d, sender, cmd, opts) do
    idempotency = Context.idempotency_key("handoff_send", cmd.request_id)

    case d.idempotency.get(d.scope, idempotency) do
      nil -> new(d, sender, cmd, opts, idempotency)
      previous -> previous
    end
  end

  defp new(d, sender, cmd, opts, idempotency) do
    actor = sender_actor!(d, sender)
    :ok = Context.writable!(d)
    anchor = anchor!(cmd)
    text = Support.text!(cmd[:text])
    to = cmd[:to] || Context.fail!(:unknown_recipient, "Say who it is for")
    recipients = recipients!(d, to, opts)

    area =
      visible_to_all!(
        d,
        if(sender == :system, do: recipients, else: [actor | recipients]),
        anchor
      )

    if sender != :system, do: :ok = Support.within_limit!(d, actor)
    days = min(max(cmd[:expires_in_days] || @default_days, 1), @max_days)
    ctx = Context.new(d, actor)
    key = if sender == :system, do: %{name: "system", id: "system"}, else: Support.key(opts)

    d.uow.in_area(d.scope, area, fn tx ->
      :ok = still!(opts[:still], tx)

      about = %{sender: actor.id, to: to, anchor: anchor}
      previous = previous!(d, tx, cmd[:supersedes], about)
      pending = if cmd[:supersedes] in [nil, ""], do: pending_on_same(d, sender, about), else: []

      handoff =
        Handoff.add_message(
          %Handoff{
            id: Context.next_id(d, "handoff"),
            sender: actor.id,
            to: to,
            agent: cmd[:agent],
            anchor: anchor,
            area: area,
            supersedes: previous && previous.id,
            created_at: Context.now(d),
            expires_at: DateTime.add(Context.now(d), days * 86_400)
          },
          Support.message(d, actor, key, text, true)
        )

      :ok = d.handoffs.save(tx, handoff)

      event =
        Context.emit(ctx, tx, "HandoffSent", "handoff:#{handoff.id}", area, %{to: to})

      Context.notify(ctx, tx, to, event, "HandoffSent: #{handoff.id} in #{area}")
      :ok = supersede(d, ctx, tx, previous, handoff.id)

      result =
        with_pending(%{handoff_id: handoff.id, expires_at: handoff.expires_at}, pending)

      :ok = d.idempotency.save(tx, idempotency, result)
      result
    end)
  end

  # The earlier handoff is read again here, locked: an acknowledgement at the same time wins or finds it replaced.
  defp previous!(_d, _tx, id, _about) when id in [nil, ""], do: nil

  defp previous!(d, tx, id, about) do
    case d.handoffs.get(tx, id) do
      nil ->
        not_replaceable!(:not_found, id, nil)

      previous ->
        case Handoff.supersedable(previous, about, Context.now(d)) do
          :ok -> previous
          {:error, reason} -> not_replaceable!(reason, id, previous)
        end
    end
  end

  defp not_replaceable!(:not_found, id, _previous),
    do: Context.fail!(:not_found, "Handoff #{id} not found")

  defp not_replaceable!(reason, id, previous) do
    why =
      case reason do
        :already_superseded -> "it was already replaced by #{previous.superseded_by}"
        :acknowledged -> "it was already acknowledged"
        :replied -> "the recipient already replied to it"
        :other_recipient -> "it went to another recipient"
        :other_anchor -> "it is about another anchor"
      end

    Context.fail!(:conflict, "Handoff #{id} cannot be replaced: #{why}. Nothing was sent")
  end

  defp supersede(_d, _ctx, _tx, nil, _by), do: :ok

  defp supersede(d, ctx, tx, previous, by) do
    :ok = d.handoffs.save(tx, Handoff.supersede(previous, by))

    Context.emit(ctx, tx, "HandoffSuperseded", "handoff:#{previous.id}", previous.area, %{
      to: previous.to,
      superseded_by: by
    })

    :ok
  end

  # The network's own notices are never replaced (SK32).
  defp pending_on_same(_d, :system, _about), do: []

  defp pending_on_same(d, _sender, about) do
    now = Context.now(d)

    for handoff <- d.handoffs.list(d.scope, %{sides: [about.sender]}),
        Handoff.supersedable(handoff, about, now) == :ok do
      [%{text: text} | _] = handoff.messages
      first_line = text |> String.split("\n") |> hd() |> String.trim()

      %{
        handoff_id: handoff.id,
        created_at: handoff.created_at,
        text: Routing.short(first_line)
      }
    end
  end

  defp with_pending(result, []), do: result

  defp with_pending(result, pending),
    do: Map.merge(result, %{pending_on_same_anchor: pending, hint: @supersede_hint})

  defp still!(nil, _tx), do: :ok

  defp still!(still, tx) do
    if still.(tx),
      do: :ok,
      else: Context.fail!(:conflict, "What this handoff is about changed: it is not sent")
  end

  defp sender_actor!(_d, :system), do: Support.system_actor()

  defp sender_actor!(d, {:member, id}), do: Context.resolve!(d, id)

  defp anchor!(cmd) do
    case for({field, type} <- @anchors, id = cmd[field], id not in [nil, ""], do: {type, id}) do
      [{type, id}] ->
        %{type: type, id: id}

      _ ->
        Context.fail!(
          :anchor_required,
          "Give exactly one of claimId, documentId, gapId, workId or area: a handoff is about something"
        )
    end
  end

  defp recipients!(d, "role:" <> _ = role, opts) do
    case Enum.map(opts[:members] || [], &Context.resolve(d, &1)) do
      [] -> Context.fail!(:unknown_recipient, "Nobody holds #{role}")
      actors -> Enum.reject(actors, &is_nil/1)
    end
  end

  defp recipients!(d, to, _opts) do
    case Context.resolve(d, to) do
      nil -> Context.fail!(:unknown_recipient, "#{to} is not a member of this network")
      actor -> [actor]
    end
  end

  # The same answer for a missing anchor and a hidden one (HO1).
  defp visible_to_all!(d, actors, anchor) do
    areas = Enum.map(actors, &Support.anchor_area(d, &1, anchor))

    if Enum.any?(areas, &is_nil/1),
      do: Context.fail!(:anchor_not_found, "#{anchor.type} #{anchor.id} not found")

    hd(areas)
  end
end
