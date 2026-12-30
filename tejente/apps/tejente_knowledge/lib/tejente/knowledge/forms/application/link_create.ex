defmodule Tejente.Knowledge.Forms.Application.LinkCreate do
  @moduledoc """
  form link-create (FM59, FM60): who decides in the area opens a link of a published form, up to 10 alive.

  `cmd`: `request_id`, `id` (the form), `name`, `ends_at` (a `DateTime`, optional), `daily_limit` (1 to
  1,000, default 100). Returns `{:ok, %{link_id, form_id, token}}`, `token` being a function: the only time
  it leaves. What is stored of the request holds no token, so the same `request_id` again answers
  `%{link_id, form_id, shown_before: true}`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.FormLink
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}) do
    Context.run(fn ->
      key = Context.idempotency_key("form_link_create", cmd.request_id)

      case d.idempotency.get(d.scope, key) do
        nil -> create(d, actor_id, cmd, key)
        done -> Map.put(done, :shown_before, true)
      end
    end)
  end

  defp create(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    form = Support.decider!(d, actor, cmd[:id], d.scope)
    ctx = Context.new(d, actor)
    {token, hash} = FormLink.new_token()
    link_id = Context.next_id(d, "formlink")

    result =
      Support.once(d, form.area, key, fn tx ->
        form = Support.decider!(d, actor, form.id, tx)
        :ok = Context.writable_area!(d, Context.must_area(d, form.area))
        :ok = published!(form)
        at = Context.now(d)
        :ok = room!(d, tx, form, at)

        link =
          Context.ok!(
            FormLink.new(%{
              id: link_id,
              form_id: form.id,
              area: form.area,
              name: cmd[:name],
              token_hash: hash,
              by: actor.id,
              at: at,
              ends_at: cmd[:ends_at],
              daily_limit: cmd[:daily_limit]
            })
          )

        :ok = d.forms.save_link(tx, link)
        Support.emit(ctx, tx, "FormLinkCreated", form, %{link_id: link.id})
        %{link_id: link.id, form_id: form.id}
      end)

    # another try of this request at the same time made the link: its token is not this one
    if result.link_id == link_id,
      do: Map.put(result, :token, fn -> token end),
      else: Map.put(result, :shown_before, true)
  end

  defp published!(%{state: :published}), do: :ok

  defp published!(form),
    do:
      Context.fail!(
        :form_not_open,
        "Form #{form.id} is #{form.state}: only a published form gets an open link"
      )

  defp room!(d, tx, form, at) do
    alive = tx |> d.forms.list_links(form.id) |> Enum.count(&FormLink.alive?(&1, at))

    if alive >= FormLink.max_alive(),
      do:
        Context.fail!(
          :limit_reached,
          "Form #{form.id} has #{FormLink.max_alive()} open links: revoke one first"
        ),
      else: :ok
  end
end
