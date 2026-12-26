defmodule Tejente.Knowledge.Follows.Application.SendMails do
  @moduledoc """
  The process that sends the mails of the workflow subscriptions (WF43–WF46, ADR-125), once per network and
  run. It forgets what is older than 48 hours, ends the subscriptions of who left or no longer sees the area,
  sends one mail per person with what waits for them, and ends those of an archived workflow with no open case
  and nothing left to send.

  Delivery is at least once: every mail is sent outside any transaction and marked on its own. Before each one
  the configuration of the network is read again and membership and access are looked at. A run sends at
  most `follow_mails_per_run` mails and starts none after `follow_send_seconds`.
  """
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
      |> d.follows.waiting_recipients(d.config.follow_mails_per_run)
      |> Enum.reduce_while(%{sent: 0, failed: 0}, fn recipient, acc ->
        if DateTime.diff(Context.now(d), started) >= d.config.follow_send_seconds,
          do: {:halt, acc},
          else: {:cont, send_to(d, recipient, acc)}
      end)

    end_finished(d)
    {:ok, result}
  end

  defp write(d, fun), do: d.uow.in_areas(d.scope, [], fun)

  # WF40: losing access ends the subscription for good, with or without something to send
  defp end_lost(d) do
    for follow <- d.follows.all(d.scope), not sees?(d, follow) do
      :ok = write(d, &d.follows.remove(&1, follow.id))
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

  defp send_to(d, recipient, acc) do
    case d.follow_mailer.current(d.scope) do
      {:ok, scope} -> deliver(%{d | scope: scope}, recipient, acc)
      :error -> acc
    end
  end

  defp deliver(d, recipient, acc) do
    actor = Context.resolve(d, recipient)
    follows = Map.new(d.follows.for_recipient(d.scope, recipient), &{&1.id, &1})
    items = d.follows.waiting(d.scope, recipient, d.config.follow_items_per_mail)

    lost =
      for {id, f} <- follows,
          is_nil(actor) or not Context.can_see_area?(d, actor, f.area),
          do: id

    Enum.each(lost, fn id -> :ok = write(d, &d.follows.remove(&1, id)) end)
    follows = Map.drop(follows, lost)

    {mine, dead} =
      items
      |> Enum.reject(&(&1.follow_id in lost))
      |> Enum.split_with(&told?(d, actor, follows[&1.follow_id], &1.data))

    if dead != [], do: :ok = write(d, &d.follows.drop(&1, Enum.map(dead, fn i -> i.seq end)))
    send_mail(d, recipient, mine, acc)
  end

  defp told?(_d, nil, _follow, _data), do: false
  defp told?(_d, _actor, nil, _data), do: false

  # WF5: only what is of a workflow they see; that a version was proposed or rejected, only to who sees it
  defp told?(d, actor, follow, data),
    do:
      Workflows.seen(d, actor, follow.workflow_id, d.scope) != nil and
        version_told?(d, actor, data)

  defp version_told?(d, actor, %{name: name} = data)
       when name in ["workflow.proposed", "workflow.rejected"] do
    type = if name == "workflow.proposed", do: "WorkflowProposed", else: "WorkflowRejected"
    Workflows.told_version?(d, actor, type, data[:version_id])
  end

  defp version_told?(_d, _actor, _data), do: true

  defp send_mail(_d, _recipient, [], acc), do: acc

  defp send_mail(d, recipient, items, acc) do
    seqs = Enum.map(items, & &1.seq)
    mail = Enum.map(items, &Map.put(&1.data, :subscription_id, &1.follow_id))

    case d.follow_mailer.deliver(d.scope, recipient, mail) do
      :ok ->
        :ok = write(d, &d.follows.mark_sent(&1, seqs, Context.now(d)))
        %{acc | sent: acc.sent + 1}

      failure ->
        # stays waiting, behind the ones not tried yet; dropped after 48 hours
        :ok = write(d, &d.follows.mark_tried(&1, seqs, Context.now(d)))
        if failure == :unavailable, do: acc, else: %{acc | failed: acc.failed + 1}
    end
  end
end
