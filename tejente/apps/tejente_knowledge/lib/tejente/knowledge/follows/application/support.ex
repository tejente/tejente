defmodule Tejente.Knowledge.Follows.Application.Support do
  @moduledoc false
  # What the use cases of the workflow subscriptions share (ADR-125): the check of `events`, whose
  # subscription may be read and the shape shown.
  alias Tejente.Knowledge.Follows.Domain.{Events, Follow, Template}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Application.Support, as: Workflows
  alias Tejente.Knowledge.Workflows.Domain.WorkflowVersion

  @no_mail "No mail is configured for this network: the subscription is kept but nothing will be sent " <>
             "until there is."
  @no_address "Your account has no e-mail address: the subscription is kept but nothing will be sent."

  @doc "The subscription of a link (WF53) in an active network; the same `not_found` for anything else."
  def linked!(%Deps{} = d, id, reader) do
    with :active <- d.network_status.status(d.scope),
         %Follow{} = follow <- id && d.follows.get(reader, id) do
      follow
    else
      _ -> Context.fail!(:not_found, "Subscription not found")
    end
  end

  @doc "The actor's own subscription in an area they see; the same `not_found` for anything else."
  def mine!(%Deps{} = d, actor, id, reader) do
    with %Follow{} = follow <- id && d.follows.get(reader, id),
         true <- follow.recipient == actor.id,
         true <- Context.can_see_area?(d, actor, follow.area) do
      follow
    else
      _ -> Context.fail!(:not_found, "Subscription #{id} not found")
    end
  end

  @doc """
  `mine!/4` of a workflow they also see (WF5): what names it answers as unknown to who no longer does. Ending
  the subscription needs only `mine!/4`.
  """
  def seen!(%Deps{} = d, actor, id, reader) do
    follow = mine!(d, actor, id, reader)

    if seen?(d, actor, follow, reader),
      do: follow,
      else: Context.fail!(:not_found, "Subscription #{id} not found")
  end

  @doc "Whether the actor sees the workflow of the follow."
  def seen?(%Deps{} = d, actor, %Follow{} = follow, reader),
    do: Workflows.seen(d, actor, follow.workflow_id, reader) != nil

  @doc """
  WF39: `events` checked against the list and against the phases of the approved version of the workflow;
  every refusal names what is wrong.
  """
  def entries!(%Deps{} = d, workflow_id, events) do
    if events in [nil, []],
      do: Context.fail!(:invalid_input, "events needs at least one {event, phases}")

    phases = approved_phases(d, workflow_id)
    Enum.map(events, &entry!(&1, phases))
  end

  defp entry!(%{} = given, phases) do
    name = given[:event]
    spec = Events.fetch(name)

    if is_nil(spec),
      do:
        Context.fail!(
          :invalid_input,
          "Unknown event #{name}. The events are: #{Enum.join(Events.names(), ", ")}"
        )

    %{event: name, phases: phases!(spec, given[:phases], phases)}
    |> put_text(spec, :title, given[:title], Template.max_title())
    |> put_text(spec, :body, given[:body], Template.max_body())
  end

  # WF49: the own title or body, left out when empty; only the fields of its event
  defp put_text(entry, spec, key, given, max) do
    text = given && Template.clean(given)

    if is_nil(text) or String.trim(text) == "" do
      entry
    else
      if Template.too_long?(text, max),
        do:
          Context.fail!(
            :invalid_input,
            "#{spec.name}: #{key} takes at most #{max} characters and #{Template.max_bytes(max)} bytes"
          )

      case Template.unknown(text, spec.fields) do
        [] ->
          Map.put(entry, key, text)

        unknown ->
          Context.fail!(
            :invalid_input,
            "#{spec.name}: #{key} cannot use #{Enum.map_join(unknown, ", ", &"{{#{&1}}}")}. " <>
              "Its fields are, each in double braces: #{Enum.join(spec.fields, ", ")}"
          )
      end
    end
  end

  defp phases!(_spec, nil, _known), do: nil

  defp phases!(%{phases?: false, name: name}, _wanted, _known),
    do: Context.fail!(:invalid_input, "#{name} takes no phases: it is a change of the workflow")

  defp phases!(spec, [], _known),
    do:
      Context.fail!(
        :invalid_input,
        "#{spec.name}: phases is empty; leave it out for every phase"
      )

  defp phases!(spec, wanted, known) do
    wanted
    |> Enum.map(fn phase ->
      Enum.find(known, &Work.same_phase?(&1, phase)) ||
        Context.fail!(
          :invalid_input,
          "#{spec.name}: the approved version has no phase #{phase}. Its phases: " <>
            if(known == [], do: "none yet", else: Enum.join(known, ", "))
        )
    end)
    |> Enum.uniq()
  end

  defp approved_phases(d, workflow_id) do
    case d.scope |> d.workflows.versions(workflow_id) |> WorkflowVersion.live() do
      nil -> []
      version -> Enum.map(version.phases, & &1.name)
    end
  end

  @doc "A subscription as it is shown: its events, with the phases a later version no longer has."
  def view(%Deps{} = d, actor, %Follow{} = follow) do
    workflow = d.workflows.get(d.scope, follow.workflow_id)
    versions = d.workflows.versions(d.scope, follow.workflow_id)
    live = WorkflowVersion.live(versions)
    known = approved_phases(d, follow.workflow_id)

    %{
      subscription_id: follow.id,
      workflow_id: follow.workflow_id,
      workflow: Workflows.summary(d, actor, workflow, versions).name,
      area: follow.area,
      events: Enum.map(follow.events, &event_view(&1, live && known))
    }
  end

  defp event_view(%{phases: phases} = entry, known) do
    gone = if phases && known, do: Enum.reject(phases, &(&1 in known)), else: []

    entry
    |> Map.take([:event, :phases, :title, :body])
    |> Map.put(:gone_phases, if(gone != [], do: gone))
    |> Context.compact()
  end

  @doc "Adds to the answer whether a mail can be sent to the person (WF47)."
  def with_mail(%Deps{} = d, actor_id, result) do
    case d.follow_mailer.status(d.scope, actor_id) do
      :ok -> Map.put(result, :mail, true)
      :no_mail -> Map.merge(result, %{mail: false, mail_note: @no_mail})
      :no_address -> Map.merge(result, %{mail: false, mail_note: @no_address})
    end
  end
end
