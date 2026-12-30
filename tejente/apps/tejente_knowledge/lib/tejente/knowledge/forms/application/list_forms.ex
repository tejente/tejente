defmodule Tejente.Knowledge.Forms.Application.ListForms do
  @moduledoc """
  form list (FM14). Who sees the area gets its forms, drafts and paused ones too; a `hidden` one only who
  writes or decides there. A member who does not see the area gets a published one when it is `listed`, or
  `inherit` in a `discoverable` area. `archived: true` lists the archived ones; `area` narrows to one.

  `cmd`: `area`, `archived`, `limit` (1–100, default 20), `cursor`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> list(d, actor_id, cmd) end) end)

  defp list(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = Page.limit!(cmd[:limit], 20, 100)

    from =
      Page.cursor!(
        :form_list,
        cmd[:cursor],
        &match?({at, id} when is_integer(at) and is_binary(id), &1)
      )

    states = if cmd[:archived], do: [:archived], else: [:draft, :published, :paused]

    found =
      for form <- d.forms.list(d.scope, %{states: states}),
          from == nil or key(form) > from,
          entry = entry(d, actor, form),
          cmd[:area] == nil or entry[:area] == cmd.area,
          do: {key(form), entry}

    {shown, more} = found |> Enum.sort_by(&elem(&1, 0)) |> Enum.split(limit)

    Context.compact(%{
      forms: Enum.map(shown, &elem(&1, 1)),
      next_cursor: if(more != [], do: Page.encode(:form_list, elem(List.last(shown), 0)))
    })
  end

  defp key(form), do: {DateTime.to_unix(form.created_at, :microsecond), form.id}

  # what the actor is given of the form, or nil
  defp entry(d, actor, form) do
    case d.areas.get(d.scope, form.area) do
      nil ->
        nil

      area ->
        sees? = Support.sees?(d, actor, form.area)
        door? = not sees? and d.access.door?(d.scope, actor, form.area)

        if listed?(d, actor, form, sees?, door?, Support.takes?(form, area)),
          do: view(form, sees?, door?)
    end
  end

  defp listed?(d, actor, %{visibility: :hidden} = form, _sees?, _door?, _takes?),
    do: Support.writes?(d, actor, form.area)

  defp listed?(_d, _actor, %{visibility: :inherit}, sees?, door?, takes?),
    do: sees? or (door? and takes?)

  defp listed?(_d, _actor, %{visibility: :listed}, sees?, _door?, takes?), do: sees? or takes?

  defp view(form, sees?, door?) do
    of_the_area =
      if sees?,
        do: %{
          state: form.state,
          visibility: form.visibility,
          version: form.version,
          draft_version: form.draft
        },
        else: %{}

    %{
      id: form.id,
      area: if(sees? or door?, do: form.area),
      name: form.name,
      description: form.description
    }
    |> Map.merge(of_the_area)
    |> Context.compact()
  end
end
