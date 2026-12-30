defmodule Tejente.Knowledge.Forms.Application.LinkRevoke do
  @moduledoc """
  form link-revoke (FM59): who decides in the area closes an open link for good.

  `cmd`: `request_id`, `id` (the link). Returns `{:ok, %{link_id, form_id, state: :revoked}}`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.FormLink
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}) do
    Context.run(fn ->
      key = Context.idempotency_key("form_link_revoke", cmd.request_id)
      Support.replay(d, key, fn -> revoke(d, actor_id, cmd, key) end)
    end)
  end

  defp revoke(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {link, _form} = Support.link!(d, actor, cmd[:id], d.scope)
    ctx = Context.new(d, actor)

    Support.once(d, link.area, key, fn tx ->
      {link, form} = Support.link!(d, actor, link.id, tx)
      revoked = Context.ok!(FormLink.revoke(link, actor.id, Context.now(d)))
      :ok = d.forms.save_link(tx, revoked)
      Support.emit(ctx, tx, "FormLinkRevoked", form, %{link_id: link.id})
      %{link_id: link.id, form_id: form.id, state: :revoked}
    end)
  end
end
