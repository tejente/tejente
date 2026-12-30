defmodule Tejente.Knowledge.Forms.Application.Spam do
  @moduledoc """
  form submission-spam with several (FM52): who decides in the area lists first what would happen to each one
  and, with `confirm`, marks them as spam, cancelling the cases nobody has started or changed.

  Instead of `ids`, the list can be asked by `link`, one open link, with `since` and `until` (FM72): up to
  100 of those still received or processed, `more: true` when there are others. Only a list by `ids` can be
  confirmed, so that what arrives after the list is never marked.

  `cmd`: `request_id`, `ids` (1 to 100) and `confirm`. Without `confirm` it changes nothing and returns
  `{:ok, %{preview: true, submissions: [%{submission_id, state, case, case_id}]}}`, `case` being `:cancel`,
  `:left` or `:none`; with it, `case` is `:cancelled`, `:left` or `:none`. Every id is checked before any is
  marked; one already marked or deleted stays as it is.
  """
  alias Tejente.Knowledge.Forms.Application.{Mark, Support}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> spam(d, actor_id, cmd) end)

  defp spam(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    if cmd[:link], do: of_link(d, actor, cmd), else: of_ids(d, actor_id, actor, cmd)
  end

  defp of_ids(d, actor_id, actor, cmd) do
    ids = ids!(cmd[:ids])
    sent = Enum.map(ids, &elem(Support.submission!(d, actor, &1, d.scope), 0))

    if cmd[:confirm] == true,
      do: %{submissions: Enum.map(sent, &mark(d, actor_id, cmd, &1))},
      else: %{preview: true, submissions: Enum.map(sent, &listed(d, &1))}
  end

  defp of_link(d, actor, cmd) do
    if cmd[:confirm] == true or cmd[:ids],
      do:
        Context.fail!(
          :invalid_input,
          "link only lists: confirm with the ids that the list gave"
        )

    {link, _form} = Support.link!(d, actor, cmd[:link], d.scope)

    page = %{
      form_id: link.form_id,
      link: link.id,
      states: [:received, :processed],
      since: cmd[:since],
      until: cmd[:until],
      limit: @max + 1
    }

    {shown, more} = d.scope |> d.forms.list_submissions(page) |> Enum.split(@max)
    listed = %{preview: true, submissions: Enum.map(shown, &listed(d, &1.submission))}
    if more == [], do: listed, else: Map.put(listed, :more, true)
  end

  defp ids!(ids) when is_list(ids) do
    ids = Enum.uniq(ids)

    if ids == [] or length(ids) > @max,
      do: Context.fail!(:invalid_input, "ids takes from 1 to #{@max} submissions")

    ids
  end

  defp ids!(_ids), do: Context.fail!(:invalid_input, "ids is a list of submission ids")

  defp markable?(sent), do: sent.state in [:received, :processed]

  defp listed(d, sent) do
    becomes =
      cond do
        sent.case_id == nil -> :none
        markable?(sent) and d.case_opener.untouched?(d, d.scope, sent.case_id) -> :cancel
        true -> :left
      end

    shown(sent, sent.state, becomes)
  end

  # one this request already marked answers what it did then
  defp mark(d, actor_id, cmd, sent) do
    request_id = "#{cmd.request_id}:#{sent.id}"
    done = d.idempotency.get(d.scope, Context.idempotency_key("form_spam", request_id))

    if markable?(sent) or done != nil do
      one = %{request_id: request_id, id: sent.id, mark: :spam}
      result = Context.ok!(Mark.run(d, actor_id, one))
      shown(sent, result.state, result[:case] || :none)
    else
      shown(sent, sent.state, if(sent.case_id, do: :left, else: :none))
    end
  end

  defp shown(sent, state, becomes),
    do:
      Context.compact(%{
        submission_id: sent.id,
        state: state,
        case: becomes,
        case_id: sent.case_id
      })
end
