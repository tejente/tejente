defmodule Tejente.Knowledge.Forms.Application.Open do
  @moduledoc """
  The page to fill in a form (FM22): while it takes submissions, any member who has the id gets the name,
  description, privacy text, fields and number of its published version, and nothing of the area, whether
  they see it or not. A form that takes nothing answers everybody as one that does not exist.

  `cmd`: `id`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> open(d, actor_id, cmd) end) end)

  defp open(d, actor_id, cmd) do
    _ = Context.resolve!(d, actor_id)
    id = cmd[:id]
    form = Support.form(d, d.scope, id)

    if not Support.takes?(form, form && d.areas.get(d.scope, form.area)),
      do: Support.not_found!(id)

    version = d.forms.get_version(d.scope, form.id, form.version)

    %{
      id: form.id,
      name: version.name,
      description: version.description,
      privacy: version.privacy,
      fields: Support.fields_view(version.fields),
      version: version.number
    }
  end
end
