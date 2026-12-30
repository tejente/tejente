defmodule Tejente.Knowledge.Forms.Application.Get do
  @moduledoc """
  form get (FM13): who sees the area reads the form with its versions. Any other member reads, of a form
  that takes submissions, its name, description, privacy text and fields, and the area only when it is
  discoverable. A form that takes nothing answers them as one that does not exist.

  Who decides there also reads its open links as `links` (FM59).

  `cmd`: `id`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> get(d, actor_id, cmd) end) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    id = cmd[:id]
    form = Support.form(d, d.scope, id) || Support.not_found!(id)

    cond do
      Support.sees?(d, actor, form.area) -> full(d, actor, form)
      Support.takes?(form, d.areas.get(d.scope, form.area)) -> outside(d, actor, form)
      true -> Support.not_found!(id)
    end
  end

  # who decides also reads its open links, never the link itself (FM59)
  defp links(d, actor, form, view) do
    if Support.decides?(d, actor, form.area),
      do: Map.put(view, :links, Support.links_view(d, form.id)),
      else: view
  end

  defp full(d, actor, form) do
    versions = d.forms.versions(d.scope, form.id)
    shown = Enum.find(versions, &(&1.number == (form.version || form.draft)))

    view = %{
      id: form.id,
      area: form.area,
      state: form.state,
      name: shown.name,
      description: shown.description,
      privacy: shown.privacy,
      fields: Support.fields_view(shown.fields),
      destination: shown.destination,
      version: form.version,
      draft_version: form.draft,
      visibility: form.visibility,
      daily_limit: form.daily_limit,
      author: form.author,
      created_at: form.created_at,
      updated_at: form.updated_at,
      published_by: form.published_by,
      published_at: form.published_at,
      versions: Enum.map(versions, &Support.version_view/1)
    }

    links(d, actor, form, Context.compact(view))
  end

  defp outside(d, actor, form) do
    version = d.forms.get_version(d.scope, form.id, form.version)

    Context.compact(%{
      id: form.id,
      area: if(d.access.door?(d.scope, actor, form.area), do: form.area),
      name: version.name,
      description: version.description,
      privacy: version.privacy,
      fields: Support.fields_view(version.fields)
    })
  end
end
