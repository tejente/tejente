defmodule Tejente.Knowledge.Forms.Application.Create do
  @moduledoc """
  form create (FM9, FM15): who writes in an area prepares a form there, a draft. `copy_of` starts from the
  name, texts and fields of another form of an area the actor sees; no submission is copied, and a copy
  into another area has no destination (FM37).

  `cmd`: `request_id`, `area`, `name`, `fields`, `description`, `privacy`, `destination`, `copy_of`. Returns
  `{:ok, %{form_id, area, state}}`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.{Form, FormVersion}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @content [:name, :description, :privacy, :fields, :destination]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}) do
    Context.run(fn ->
      key = Context.idempotency_key("form_create", cmd.request_id)
      Support.replay(d, key, fn -> create(d, actor_id, cmd, key) end)
    end)
  end

  defp create(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = area!(d, actor, cmd[:area])
    base = base(d, actor, cmd[:copy_of], area.id)
    changes = cmd |> Map.take(@content) |> Context.compact()
    ctx = Context.new(d, actor)

    Support.once(d, area.id, key, fn tx ->
      Support.writer!(d, actor, area.id)
      :ok = Context.writable_area!(d, Context.must_area(d, area.id))
      at = Context.now(d)

      attrs = %{
        form_id: Context.next_id(d, "form"),
        number: 1,
        area: area.id,
        by: actor.id,
        at: at
      }

      version = Context.ok!(FormVersion.draft(attrs, base, changes))

      form =
        Form.new(%{
          id: version.form_id,
          area: area.id,
          by: actor.id,
          at: at,
          name: version.name,
          description: version.description
        })

      :ok = d.forms.save(tx, form)
      :ok = d.forms.save_version(tx, version)
      Support.emit(ctx, tx, "FormCreated", form, %{version: 1})
      %{form_id: form.id, area: form.area, state: form.state}
    end)
  end

  defp area!(d, actor, id) do
    if !id or !Support.sees?(d, actor, id),
      do: Context.fail!(:area_not_found, "Area #{id} not found")

    Support.writer!(d, actor, id)
    Context.must_area(d, id)
  end

  defp base(_d, _actor, nil, _area), do: %{}

  # what the published version says, or the draft of a form never published
  defp base(d, actor, id, area) do
    source = Support.seen!(d, actor, id, d.scope)
    version = d.forms.get_version(d.scope, source.id, source.version || source.draft)
    content = Map.take(version, @content)
    if source.area == area, do: content, else: Map.delete(content, :destination)
  end
end
