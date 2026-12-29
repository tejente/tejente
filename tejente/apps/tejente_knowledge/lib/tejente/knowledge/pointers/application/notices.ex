defmodule Tejente.Knowledge.Pointers.Application.Notices do
  @moduledoc false
  # What a broken or stale pointer does to the people who answer for it (PT32, PT33, ADR-063): a handoff to the
  # owner of its area, once per episode, and a gap when nobody answered in time, which verifying closes. A
  # handoff is read by its two sides and a gap by whoever sees the area, and neither may say more than the
  # pointer does: a name or a reason only reaches someone who sees the destination too.
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Pointers.Application.Support
  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRevision}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @unresolved [:open, :proposed, :predicted]

  @doc """
  Sends the handoff of the open episode, if nobody was told yet, and records it: `:told`, `:nothing` (there was
  nothing to tell) or `:failed`. Never raises: what made the pointer broken or stale stays, and the next pass of
  the health process tries again.
  """
  @spec tell_owner(Deps.t(), String.t()) :: :told | :nothing | :failed
  def tell_owner(%Deps{} = d, pointer_id) do
    with %Pointer{state: :active, episode: %{notified_at: nil} = episode} = pointer <-
           d.pointers.get(d.scope, pointer_id),
         # who is told is the owner the area has now (PF13)
         d = Deps.current(d),
         {:ok, _} <- send_handoff(d, pointer, episode) do
      d.uow.in_area(d.scope, pointer.area, fn tx ->
        record_told(d, tx, pointer_id, episode.since)
      end)

      :told
    else
      # the pointer changed while the notice was being written (retired, or its destination deleted)
      {:error, %{code: :conflict}} -> :nothing
      {:error, _} -> :failed
      _ -> :nothing
    end
  rescue
    _ -> :failed
  end

  # Only the episode that was told: another may have replaced it while the handoff went out.
  defp record_told(d, tx, id, since) do
    case d.pointers.get(tx, id) do
      %Pointer{episode: %{since: ^since}} = current ->
        d.pointers.save(tx, Pointer.notified(current, Context.now(d)))

      _ ->
        :ok
    end
  end

  defp send_handoff(d, pointer, episode) do
    area = Context.must_area(d, pointer.area)

    owners =
      for a <- d.access.actors(d.scope), a.kind == :person, area.owner in a.roles, do: a

    cmd = %{
      request_id: "pointer_health:#{pointer.id}:#{DateTime.to_iso8601(episode.since)}",
      to: area.owner,
      area: area.id,
      text: handoff_text(d, pointer, episode, owners)
    }

    Send.run_as_system(d, cmd, %{
      members: Enum.map(owners, & &1.id),
      # under the lock of the area, which a deletion of the destination also takes: the text carries the name
      # and the reason, and must not be saved after the purge
      still: &same_episode?(d, &1, pointer.id, episode.since)
    })
  end

  defp same_episode?(d, tx, id, since),
    do: match?(%Pointer{state: :active, episode: %{since: ^since}}, d.pointers.get(tx, id))

  defp handoff_text(d, pointer, episode, owners) do
    seen? =
      owners != [] and
        Enum.all?(owners, &(Support.destination(d, &1, pointer.destination, d.scope) != nil))

    subject =
      if seen?,
        do: ~s|Pointer "#{pointer.name}" (#{pointer.id}) of area #{pointer.area}|,
        else: "A pointer (#{pointer.id}) of area #{pointer.area}"

    "#{subject} #{problem(d, pointer, episode, seen?)} Check it and then verify it (pointer verify, outcome ok), " <>
      "revise it or retire it. Without an answer in #{d.config.pointer_unanswered_days} days a gap is opened in " <>
      "the area."
  end

  defp problem(_d, pointer, %{kind: :broken}, true),
    do: "was marked broken: #{pointer.broken_reason}."

  defp problem(_d, _pointer, %{kind: :broken}, false), do: "was marked broken."

  defp problem(d, _pointer, %{kind: :stale}, _seen?),
    do: "has not been verified in more than #{d.config.pointer_freshness_days} days."

  @doc """
  Whether the owner answered since the episode began (PT33): verifying and retiring end it, so what is left is
  a change of instructions from who can approve in the area, or one they approved.
  """
  @spec answered?(Deps.t(), Pointer.t()) :: boolean()
  def answered?(%Deps{} = d, %Pointer{episode: %{since: since}} = pointer) do
    Enum.any?(d.pointers.revisions(d.scope, pointer.id), &answer?(d, &1, since))
  end

  # A change proposed once the problem began, by someone who decides in the area.
  defp answer?(d, %PointerRevision{state: :pending} = r, since) do
    case DateTime.compare(r.created_at, since) != :lt && Context.resolve(d, r.author) do
      %{} = author -> Support.approver?(d, author, r.area)
      _ -> false
    end
  end

  # A change approved after it began. Strictly after: what already ruled when it broke answers nothing.
  defp answer?(_d, %PointerRevision{state: :approved} = r, since),
    do: DateTime.compare(r.decided_at, since) == :gt

  defp answer?(_d, _revision, _since), do: false

  @doc """
  Opens the gap of an episode nobody answered. Returns its id, or `nil` when there is nothing to open (the
  pointer changed, or the owner answered) or the question could not be indexed yet.
  """
  @spec open_gap(Deps.t(), Pointer.t()) :: String.t() | nil
  def open_gap(%Deps{} = d, %Pointer{episode: episode} = pointer) do
    question = question(d, pointer)

    case d.embedder.embed(d.scope, [question], :query) do
      {:ok, [vector]} -> insert_gap(d, pointer.id, pointer.area, episode.since, question, vector)
      {:error, _} -> nil
    end
  end

  # The name is only said when whoever sees the area of the pointer sees its destination too: the same area.
  defp question(d, pointer) do
    case d.entities.get(d.scope, pointer.destination) do
      %{area: area} when area == pointer.area ->
        ~s|How is the data of "#{pointer.name}" reached now? Its pointer (#{pointer.id}) does not resolve or was not verified.|

      _ ->
        "A pointer (#{pointer.id}) does not resolve or was not verified: how is its data reached now?"
    end
  end

  defp insert_gap(d, id, area, since, question, vector) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_area(d.scope, area, fn tx ->
      case d.pointers.get(tx, id) do
        %Pointer{state: :active, episode: %{since: ^since, gap_id: nil}} = current ->
          gap = register(d, tx, area, question, vector)
          :ok = d.pointers.save(tx, Pointer.gap_opened(current, gap.id))

          Context.emit(ctx, tx, "GapRegistered", "gap:#{gap.id}", area, %{
            question: question,
            count: 0
          })

          gap.id

        _ ->
          nil
      end
    end)
  end

  defp register(d, tx, area, question, vector) do
    model = d.embedder.model(d.scope)

    gap = %Gap{
      id: Context.next_id(d, "gap"),
      question: question,
      vector: vector,
      vector_model: model,
      area: area,
      kind: :real,
      state: :open,
      origin: :reported,
      requesters: [],
      roles: [],
      count: 0
    }

    :ok = d.vectors.upsert(tx, gap.id, vector, %{kind: :gap, area: area, model: model})
    :ok = d.gaps.save(tx, gap)
    gap
  end

  @doc "Closes the gap the pointer's problem opened, if it is still unresolved. Returns its id, or `nil`."
  @spec close_gap(Deps.t(), Context.t(), term(), Pointer.t()) :: String.t() | nil
  def close_gap(%Deps{} = d, ctx, tx, %Pointer{episode: %{gap_id: id}} = pointer)
      when is_binary(id) do
    case d.gaps.get(tx, id) do
      %Gap{state: state} = gap when state in @unresolved ->
        :ok =
          d.gaps.save(tx, %{
            gap
            | state: :closed,
              close_reason: :live_data,
              proposal: pointer.id,
              closed_at: Context.now(d)
          })

        event =
          Context.emit(ctx, tx, "GapClosed", "gap:#{gap.id}", gap.area, %{
            reason: :live_data,
            pointer: pointer.id
          })

        for requester <- gap.requesters,
            do:
              Context.notify(
                ctx,
                tx,
                requester,
                event,
                ~s(Your question "#{gap.question}" was closed: live_data)
              )

        gap.id

      _ ->
        nil
    end
  end

  def close_gap(_d, _ctx, _tx, _pointer), do: nil
end
