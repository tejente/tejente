defmodule Tejente.Knowledge.Forms.Application.OpenByLink do
  @moduledoc """
  The public page of an open link (FM64): the name, description, privacy text, fields and number of the
  published version, whatever the visibility of the form (FM62), and whether the link is full today. Nothing
  of the area, of the form's id, of the link or of what was sent.

  `input`: `token` and, when the sender saw a version that is no longer the one, `seen`: the fields of that
  published version come as `seen_fields`, for the server to keep what still fits (FM68), never to be shown.
  Every link that does not work answers `{:error, %{code: :link_gone}}`.
  """
  alias Tejente.Knowledge.Forms.Application.{ByLink, Support}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input),
    do: Context.run(fn -> Deps.reading(d, fn -> open(d, input) end) end)

  defp open(d, input) do
    {link, form, _area} = ByLink.open!(d, d.scope, input[:token])
    version = d.forms.get_version(d.scope, form.id, form.version)
    today = DateTime.to_date(Context.now(d))
    full? = d.forms.link_day(d.scope, link.id, today).sent >= link.daily_limit

    Context.compact(%{
      name: version.name,
      description: version.description,
      privacy: version.privacy,
      fields: Support.fields_view(version.fields),
      version: version.number,
      full_until: if(full?, do: Support.next_day(today)),
      seen_fields: seen(d, form, input[:seen])
    })
  end

  # only a version that was published before this one
  defp seen(d, form, number) when is_integer(number) and number >= 1 do
    with true <- number < form.version,
         %{state: :published, fields: fields} <- d.forms.get_version(d.scope, form.id, number) do
      Support.fields_view(fields)
    else
      _ -> nil
    end
  end

  defp seen(_d, _form, _number), do: nil
end
