defmodule Tejente.Knowledge.Forms.Application.Submit do
  @moduledoc """
  form submit (FM9-FM11, FM16): any member who has the id sends data through a published form. Every field
  is checked, the forbidden data of the area refused, the same `request_id` makes no second submission and
  the form takes as many a day (UTC) as its limit says; who owns the area is told once when it reaches 80 %
  and once when it is full.

  `cmd`: `request_id`, `id`, `data` (value by field key) and, from a page, the `version` it showed (FM23). `opts`: `origin` (`:agent`, the default, or
  `:web`). Returns `{:ok, %{submission_id, form_id, submitted_at}}`.

  Of a form with a destination, the case is opened after the submission is stored, on its own (FM39): what
  cannot be opened stays with the reason, and `submit` answers the same.

  What was sent goes to the submission and nowhere else: not to the event, the notice, the stored result nor
  an error. An unexpected failure is raised again without what it held, which could be part of it.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.{Submission, Values}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}) do
    Support.quietly("form submit", fn ->
      with {:ok, result} <- once(d, actor_id, cmd, opts) do
        # whatever it does, the submission is in: its result is never that of the case
        _ = d.case_opener.open(d, result.submission_id, opts)
        {:ok, result}
      end
    end)
  end

  defp once(d, actor_id, cmd, opts) do
    Context.run(fn ->
      key = Context.idempotency_key("form_submit", cmd.request_id)
      Support.replay(d, key, fn -> submit(d, actor_id, cmd, opts, key) end)
    end)
  end

  defp submit(d, actor_id, cmd, opts, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    form = open!(d, actor, cmd[:id], d.scope)
    ctx = Context.new(d, actor)

    Support.once(d, form.area, key, fn tx ->
      form = open!(d, actor, form.id, tx)
      area = Context.must_area(d, form.area)
      version = d.forms.get_version(tx, form.id, form.version)
      at = Context.now(d)
      today = DateTime.to_date(at)
      day = d.forms.day(tx, form.id, today)
      :ok = same_version!(form, cmd[:version])
      :ok = room!(form, day, today)
      data = Context.ok!(Values.check(version.fields, cmd[:data]))
      :ok = allowed!(d, area, data)

      sent =
        Submission.new(%{
          id: Context.next_id(d, "submission"),
          form_id: form.id,
          version: form.version,
          area: form.area,
          origin: Map.get(opts, :origin, :agent),
          by: actor.id,
          at: at,
          data: data
        })

      :ok = d.forms.save_submission(tx, sent)

      event =
        Support.emit(ctx, tx, "FormSubmitted", form, %{
          submission_id: sent.id,
          version: form.version
        })

      day = tell(ctx, tx, area, form, event, %{day | sent: day.sent + 1})
      :ok = d.forms.save_day(tx, form.id, today, day)
      %{submission_id: sent.id, form_id: form.id, submitted_at: at}
    end)
  end

  # who does not see the area is told the same of a form that takes nothing and of one that does not exist
  defp open!(d, actor, id, reader) do
    form = Support.form(d, reader, id)
    area = form && d.areas.get(d.scope, form.area)

    cond do
      Support.takes?(form, area) ->
        form

      form && Support.sees?(d, actor, form.area) ->
        :ok = Context.writable_area!(d, area)

        Context.fail!(
          :form_not_open,
          "Form #{id} is #{form.state}: only a published form takes submissions"
        )

      true ->
        Support.not_found!(id)
    end
  end

  # a page says which version it showed (FM23); an agent says none
  defp same_version!(%{version: version}, seen) when seen in [nil, version], do: :ok

  defp same_version!(form, _seen) do
    Context.fail!(
      :form_changed,
      "Form #{form.id} changed: its fields are those of version #{form.version}"
    )
  end

  defp room!(%{daily_limit: limit}, %{sent: sent}, _today) when sent < limit, do: :ok

  defp room!(form, _day, today) do
    tomorrow = DateTime.new!(Date.add(today, 1), ~T[00:00:00], "Etc/UTC")

    Context.fail!(
      :daily_limit_reached,
      "Form #{form.id} takes no more submissions until #{DateTime.to_iso8601(tomorrow)}"
    )
  end

  defp allowed!(d, area, data) do
    Enum.each(data, fn {key, value} ->
      case d.forbidden.detect(to_string(value), area.policy.forbidden_data) do
        [] ->
          :ok

        [found | _] ->
          Context.fail!(
            :forbidden_data,
            "The field \"#{key}\" holds forbidden data (#{found.rule}) that this form does not take",
            %{field: key}
          )
      end
    end)
  end

  defp tell(ctx, tx, area, form, event, day) do
    limit = form.daily_limit

    cond do
      day.sent >= limit and not day.told_full ->
        notify(ctx, tx, area, form, event, "is full: it reached its daily limit of #{limit}")
        %{day | told_near: true, told_full: true}

      # 80 % of the limit, rounded up
      day.sent >= div(limit * 4 + 4, 5) and not day.told_near ->
        notify(ctx, tx, area, form, event, "reached 80 % of its daily limit of #{limit}")
        %{day | told_near: true}

      true ->
        day
    end
  end

  defp notify(ctx, tx, area, form, event, what),
    do:
      Context.notify(
        ctx,
        tx,
        area.owner,
        event,
        "Form #{form.id} (#{form.name}) #{what}",
        form.id
      )
end
