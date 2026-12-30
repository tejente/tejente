defmodule Tejente.Knowledge.Forms.Application.Publish do
  @moduledoc """
  form publish (FM5, FM7): who decides in the area puts the draft in force, and it also resumes a paused
  form. An area holds one published or paused form: another is refused naming the one to archive first.

  `cmd`: `request_id`, `id`. Returns `{:ok, %{form_id, state, version}}`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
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
      at = Context.now(d)
      published = Context.ok!(Form.publish(form, actor.id, at))
      :ok = place!(d, tx, form)
      published = put_in_force(d, tx, form, published, actor, at)
      :ok = d.forms.save(tx, published)
      Support.emit(ctx, tx, "FormPublished", published, %{version: published.version})
      %{form_id: published.id, state: published.state, version: published.version}
    end)
  end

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
    :ok = d.forms.save_version(tx, FormVersion.publish(draft, actor.id, at))
    %{published | name: draft.name, description: draft.description}
  end
end
