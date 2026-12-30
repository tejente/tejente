defmodule Tejente.Knowledge.Forms.Application.Publish do
  @moduledoc """
  form publish (FM5, FM7): who decides in the area puts the draft in force, and it also resumes a paused
  form. An area holds one published or paused form: another is refused naming the one to archive first. A
  draft with a destination is checked against the workflow of the area (FM36).

  `cmd`: `request_id`, `id` and `resume: true` to only resume (FM26). Returns `{:ok, %{form_id, state, version}}`.
  """
  alias Tejente.Knowledge.Forms.Application.{Destinations, Support}
  alias Tejente.Knowledge.Forms.Domain.{Form, FormVersion}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}) do
    Context.run(fn ->
      key = Context.idempotency_key("form_publish", cmd.request_id)
      Support.replay(d, key, fn -> publish(d, actor_id, cmd, key) end)
    end)
  end

  defp publish(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    form = Support.decider!(d, actor, cmd[:id], d.scope)
    ctx = Context.new(d, actor)

    Support.once(d, form.area, key, fn tx ->
      form = Support.decider!(d, actor, form.id, tx)
      :ok = Context.writable_area!(d, Context.must_area(d, form.area))
      :ok = only_resume!(form, cmd[:resume])
      at = Context.now(d)
      published = Context.ok!(Form.publish(form, actor.id, at))
      :ok = place!(d, tx, form)
      published = put_in_force(d, tx, form, published, actor, at)
      :ok = d.forms.save(tx, published)
      Support.emit(ctx, tx, "FormPublished", published, %{version: published.version})
      result = %{form_id: published.id, state: published.state, version: published.version}
      Destinations.warned(d, tx, result, published, published.version)
    end)
  end

  # `resume: true` (FM26): a paused form comes back as it was, and no draft goes in force unseen
  defp only_resume!(_form, resume) when resume in [nil, false], do: :ok
  defp only_resume!(%Form{state: :paused, draft: nil}, _resume), do: :ok

  defp only_resume!(%Form{state: :paused} = form, _resume),
    do: Context.fail!(:draft_waiting, "Form #{form.id} has a draft: publish it to resume")

  defp only_resume!(form, _resume),
    do: Context.fail!(:invalid_transition, "Form #{form.id} is #{form.state}")

  defp place!(d, tx, form) do
    holding = d.forms.list(tx, %{areas: [form.area], states: Form.holding_states()})

    case Enum.reject(holding, &(&1.id == form.id)) do
      [] ->
        :ok

      [other | _] ->
        Context.fail!(
          :area_has_form,
          "Area #{form.area} already has a #{other.state} form: #{other.id} (#{other.name}). " <>
            "Archive it first"
        )
    end
  end

  defp put_in_force(_d, _tx, %Form{draft: nil}, published, _actor, _at), do: published

  defp put_in_force(d, tx, form, published, actor, at) do
    draft = d.forms.get_version(tx, form.id, form.draft)
    :ok = Destinations.check!(d, tx, Context.must_area(d, form.area), draft.destination)
    :ok = d.forms.save_version(tx, FormVersion.publish(draft, actor.id, at))
    %{published | name: draft.name, description: draft.description}
  end
end
