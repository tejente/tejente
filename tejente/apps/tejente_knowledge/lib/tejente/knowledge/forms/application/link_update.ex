defmodule Tejente.Knowledge.Forms.Application.LinkUpdate do
  @moduledoc """
  form link-update (FM78): who decides in the area changes the daily limit of a living link. What came in
  today stays counted, so a full link that is given more takes more the same day, and the owner of the area
  is still told at most once at 80 % and once at 100 % of a day.

  `cmd`: `request_id`, `id` (the link), `daily_limit` (1 to 1,000). Returns
  `{:ok, %{link_id, form_id, daily_limit}}`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.FormLink
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}) do
    Context.run(fn ->
      key = Context.idempotency_key("form_link_update", cmd.request_id)
      Support.replay(d, key, fn -> update(d, actor_id, cmd, key) end)
    end)
  end

  defp update(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {link, _form} = Support.link!(d, actor, cmd[:id], d.scope)
    ctx = Context.new(d, actor)

    Support.once(d, link.area, key, fn tx ->
      {link, form} = Support.link!(d, actor, link.id, tx)
      :ok = Context.writable_area!(d, Context.must_area(d, form.area))
      changed = Context.ok!(FormLink.limit(link, cmd[:daily_limit], Context.now(d)))
      :ok = d.forms.save_link(tx, changed)
      Support.emit(ctx, tx, "FormLinkUpdated", form, %{link_id: link.id})
      %{link_id: link.id, form_id: form.id, daily_limit: changed.daily_limit}
    end)
  end
end
