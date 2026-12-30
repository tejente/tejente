defmodule Tejente.Knowledge.Forms.Application.Update do
  @moduledoc """
  form update (FM6, FM12): `name`, `description`, `fields`, `privacy` and `destination` change the draft, making one over
  the published version when there is none; who writes in the area does it, and nothing changes for who
  sends until `publish`. `visibility` and `daily_limit` belong to the form and count at once: only who
  decides changes them.

  `cmd`: `request_id`, `id` and what changes. Returns `{:ok, %{form_id, state, draft_version}}`.
  """
  alias Tejente.Knowledge.Forms.Application.{Destinations, Support}
  alias Tejente.Knowledge.Forms.Domain.{Form, FormVersion}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @content [:name, :description, :privacy, :fields, :destination]
  @settings [:visibility, :daily_limit]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}) do
    Context.run(fn ->
      key = Context.idempotency_key("form_update", cmd.request_id)
      Support.replay(d, key, fn -> update(d, actor_id, cmd, key) end)
    end)
  end

  defp update(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    content = cmd |> Map.take(@content) |> Context.compact()
    settings = cmd |> Map.take(@settings) |> Context.compact()
    form = allowed!(d, actor, cmd[:id], d.scope, content, settings)

    if content == %{} and settings == %{},
      do:
        Context.fail!(
          :invalid_input,
          "update needs something to change: name, description, fields, privacy, destination, visibility or dailyLimit"
        )

    ctx = Context.new(d, actor)

    Support.once(d, form.area, key, fn tx ->
      form = allowed!(d, actor, form.id, tx, content, settings)
      at = Context.now(d)
      form = if settings == %{}, do: form, else: Context.ok!(Form.settings(form, settings, at))
      form = if content == %{}, do: form, else: draft(d, tx, actor, form, content, at)
      :ok = d.forms.save(tx, form)
      type = if content == %{}, do: "FormSettingsChanged", else: "FormUpdated"
      Support.emit(ctx, tx, type, form, Context.compact(%{version: form.draft}))

      result =
        Context.compact(%{form_id: form.id, state: form.state, draft_version: form.draft})

      Destinations.warned(d, tx, result, form, form.draft || form.version)
    end)
  end

  defp allowed!(d, actor, id, reader, content, settings) do
    form = Support.seen!(d, actor, id, reader)
    if content != %{}, do: Support.writer!(d, actor, form.area)
    if settings != %{}, do: Support.decider!(d, actor, id, reader), else: form
  end

  defp draft(d, tx, actor, %Form{state: state} = form, content, at) do
    if state == :archived, do: Context.fail!(:invalid_transition, "Form #{form.id} is archived")
    :ok = Context.writable_area!(d, Context.must_area(d, form.area))

    number = form.draft || form.version + 1
    base = d.forms.get_version(tx, form.id, form.draft || form.version)

    attrs = %{form_id: form.id, number: number, area: form.area, by: actor.id, at: at}
    version = Context.ok!(FormVersion.draft(attrs, Map.from_struct(base), content))
    :ok = d.forms.save_version(tx, version)

    form = %{form | draft: number, updated_at: at}

    # a form never published is called what its draft says
    if form.version,
      do: form,
      else: %{form | name: version.name, description: version.description}
  end
end
