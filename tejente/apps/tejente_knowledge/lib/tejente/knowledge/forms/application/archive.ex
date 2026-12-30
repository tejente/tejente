defmodule Tejente.Knowledge.Forms.Application.Archive do
  @moduledoc """
  form archive (FM5): the form is put away for good and frees the place of its area. What it was sent stays. Only who decides in the area.

  `cmd`: `request_id`, `id`. Returns `{:ok, %{form_id, state}}`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.Form
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}) do
    Context.run(fn ->
      key = Context.idempotency_key("form_archive", cmd.request_id)
      Support.replay(d, key, fn -> archive(d, actor_id, cmd, key) end)
    end)
  end

  defp archive(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    form = Support.decider!(d, actor, cmd[:id], d.scope)
    ctx = Context.new(d, actor)

    Support.once(d, form.area, key, fn tx ->
      form = Support.decider!(d, actor, form.id, tx)
      changed = Context.ok!(Form.archive(form, actor.id, Context.now(d)))
      :ok = d.forms.save(tx, changed)
      Support.emit(ctx, tx, "FormArchived", changed, %{})
      %{form_id: changed.id, state: changed.state}
    end)
  end
end
