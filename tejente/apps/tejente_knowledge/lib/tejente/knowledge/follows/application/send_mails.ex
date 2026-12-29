defmodule Tejente.Knowledge.Follows.Application.SendMails do
  @moduledoc """
  The process that sends the mails of the workflow subscriptions (WF43–WF46, ADR-125), once per network and
  run. It forgets what is older than 48 hours, ends the subscriptions of who left or no longer sees the area,
  sends each person what waits for them, and ends those of an archived workflow with no open case and nothing
  left to send. What has its own title or body goes in its own mail and the rest grouped (WF50); above
  `follow_mails_per_hour` everything goes in one grouped mail, once by hour, and what comes after waits (WF51).

  Delivery is at least once: every mail is sent outside any transaction and marked on its own. Before each one
  the configuration of the network is read again and membership and access are looked at. A run sends at
  most `follow_mails_per_run` mails and starts none after `follow_send_seconds`.
  """
  alias Tejente.Knowledge.Follows.Application.Summary
  alias Tejente.Knowledge.Follows.Domain.Follow
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Workflows.Application.Support, as: Workflows

  @keep_hours 48

  @spec run(Deps.t(), map()) :: {:ok, %{sent: non_neg_integer(), failed: non_neg_integer()}}
  def run(%Deps{} = d, _opts \\ %{}) do
    started = Context.now(d)
    :ok = write(d, &d.follows.purge(&1, DateTime.add(started, -@keep_hours, :hour)))
    end_lost(d)

    result =
      d.scope
      |> d.follows.waiting_recipients(
        d.config.follow_mails_per_run,
        hour_ago(d),
        d.config.follow_mails_per_hour
      )
      |> Enum.reduce(%{sent: 0, failed: 0}, &send_to(d, &1, &2, started))

    end_finished(d)
    {:ok, result}
  end

  defp write(d, fun), do: d.uow.in_areas(d.scope, [], fun)

  # WF40: losing access ends the subscription for good, with or without something to send
  defp end_lost(d) do
    case Enum.reject(d.follows.all(d.scope), &sees?(d, &1)) do
      [] ->
        :ok

      lost ->
        # for good: confirmed with the configuration of now (PF13)
        now = Deps.current(d)

        for follow <- lost, not sees?(now, follow) do
          :ok = write(d, &d.follows.remove(&1, follow.id))
        end
    end
  end

  defp sees?(d, follow) do
    actor = Context.resolve(d, follow.recipient)
    actor != nil and Context.can_see_area?(d, actor, follow.area)
  end

  defp end_finished(d) do
    for follow <- d.follows.all(d.scope), finished?(d, follow) do
      :ok = write(d, &d.follows.remove(&1, follow.id))
    end
  end

  defp finished?(d, follow) do
    case d.workflows.get(d.scope, follow.workflow_id) do
      %{state: :archived} ->
        # the cases first: one that finishes after this read is still seen open, and one that finished
        # before it has its mail queued already
        not Enum.any?(
          d.cases.list(d.scope, %{areas: [follow.area], states: [:open]}),
          &(&1.workflow_id == follow.workflow_id)
        ) and not d.follows.waiting?(d.scope, follow.id)

      _ ->
        false
    end
  end

  # one mail at a time, each with the network as it is then, until nothing is left for this person
  defp send_to(d, recipient, acc, started) do
    with false <- spent?(d, acc, started),
         {:ok, scope} <- d.follow_mailer.current(d.scope),
         {:sent, acc} <- deliver(%{d | scope: scope}, recipient, acc) do
      send_to(d, recipient, acc, started)
    else
      {:done, acc} -> acc
      _ -> acc
    end
  end

  defp spent?(d, acc, started),
    do:
      acc.sent + acc.failed >= d.config.follow_mails_per_run or
        DateTime.diff(Context.now(d), started) >= d.config.follow_send_seconds

  # what waits is read before the subscriptions, so that what was queued for one made in between has it
  defp deliver(d, recipient, acc) do
    items = d.follows.waiting(d.scope, recipient, d.config.follow_items_per_mail)
    actor = Context.resolve(d, recipient)
    follows = Map.new(d.follows.for_recipient(d.scope, recipient), &{&1.id, &1})

    lost =
      for {id, f} <- follows,
          is_nil(actor) or not Context.can_see_area?(d, actor, f.area),
          do: id

    Enum.each(lost, fn id -> :ok = write(d, &d.follows.remove(&1, id)) end)
    follows = Map.drop(follows, lost)
    items = Enum.reject(items, &(&1.follow_id in lost))

    # WF5: one look by subscription at whether the workflow is still seen
    seen =
      for {id, f} <- follows,
          Enum.any?(items, &(&1.follow_id == id)),
          Workflows.seen(d, actor, f.workflow_id, d.scope) != nil,
          into: MapSet.new(),
          do: id

    {mine, dead} =
      Enum.split_with(
        items,
        &(MapSet.member?(seen, &1.follow_id) and version_told?(d, actor, &1.data))
      )

    if dead != [], do: :ok = write(d, &d.follows.drop(&1, Enum.map(dead, fn i -> i.seq end)))

    # the ones never tried first, then the least recently tried: a mail that fails does not hold back the
    # others
    case Enum.sort_by(mine, &{tried(&1), &1.seq}) do
      [] -> {:done, acc}
      mine -> send_next(d, recipient, actor, follows, mine, acc)
    end
  end

  defp tried(%{tried_at: nil}), do: 0
  defp tried(%{tried_at: at}), do: DateTime.to_unix(at, :microsecond)

  # below the limit a mail takes what was never tried, or what failed together: what fails is not joined by
  # later items
  defp batch([first | _] = rows), do: Enum.filter(rows, &(&1[:tried_at] == first[:tried_at]))

  defp hour_ago(d), do: DateTime.add(Context.now(d), -1, :hour)

  # that a version was proposed or rejected is told only to who sees it (WF5)
  defp version_told?(d, actor, %{name: name} = data)
       when name in ["workflow.proposed", "workflow.rejected"] do
    type = if name == "workflow.proposed", do: "WorkflowProposed", else: "WorkflowRejected"
    Workflows.told_version?(d, actor, type, data[:version_id])
  end

  defp version_told?(_d, _actor, _data), do: true

  # WF51: below the hourly limit, the next own mail or the grouped one; above it, one grouped mail with
  # what fits, once by hour, and after it what comes waits
  defp send_next(d, recipient, actor, follows, mine, acc) do
    mails = d.follows.mails_since(d.scope, recipient, hour_ago(d))

    cond do
      length(mails) < d.config.follow_mails_per_hour ->
        {items, batch} = next_mail(d, actor, follows, mine)
        send_mail(d, recipient, items, batch, false, acc)

      true not in mails ->
        send_mail(d, recipient, Enum.map(mine, &item(d, actor, &1, nil)), mine, true, acc)

      true ->
        # waiting for the hour is not a try
        {:done, acc}
    end
  end

  # {the items of the mail, the rows of the queue it answers for}
  defp next_mail(d, actor, follows, [first | _] = mine) do
    template = &Follow.template(follows[&1.follow_id], &1.data.name)

    case template.(first) do
      nil ->
        grouped = mine |> batch() |> Enum.filter(&is_nil(template.(&1)))
        {Enum.map(grouped, &item(d, actor, &1, nil)), grouped}

      own ->
        {[item(d, actor, first, own)], [first]}
    end
  end

  defp item(d, actor, row, template) do
    data = Map.put(row.data, :subscription_id, row.follow_id)
    data = if template, do: Map.put(data, :template, template), else: data

    case data.name == "case.finished" && Summary.of(d, actor, data[:case_id]) do
      %{} = summary -> Map.put(data, :summary, summary)
      _ -> data
    end
  end

  defp seqs(rows), do: Enum.map(rows, & &1.seq)

  defp send_mail(d, recipient, items, rows, over_limit?, acc) do
    case d.follow_mailer.deliver(d.scope, recipient, items, %{over_limit: over_limit?}) do
      :ok ->
        :ok =
          write(d, fn tx ->
            :ok = d.follows.mark_sent(tx, seqs(rows), Context.now(d))
            d.follows.record_mail(tx, recipient, Context.now(d), over_limit?)
          end)

        {:sent, %{acc | sent: acc.sent + 1}}

      # no mail configured, or no address: nothing was tried
      :unavailable ->
        {:done, acc}

      _refused ->
        # stays waiting, behind the ones not tried yet; dropped after 48 hours
        :ok = write(d, &d.follows.mark_tried(&1, tried_now(rows, over_limit?), Context.now(d)))
        {:done, %{acc | failed: acc.failed + 1}}
    end
  end

  # the mail above the limit takes everything: only what it tried first is marked, so that what failed
  # before stays apart from the rest
  defp tried_now(rows, false), do: seqs(rows)
  defp tried_now(rows, true), do: rows |> Enum.filter(&is_nil(&1[:tried_at])) |> seqs()
end
