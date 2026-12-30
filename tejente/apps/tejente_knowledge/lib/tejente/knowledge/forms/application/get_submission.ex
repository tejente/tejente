defmodule Tejente.Knowledge.Forms.Application.GetSubmission do
  @moduledoc """
  form submission-get (FM17, FM48): one submission with the fields of the version it came with, for who
  decides in the area and whoever has a work of the case it opened while that work is open (`Beside`).
  `cmd`: `id`.
  """
  alias Tejente.Knowledge.Forms.Application.{Beside, Support}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> get(d, actor_id, cmd) end) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    {sent, form} = Beside.readable!(d, actor, cmd[:id], d.scope)
    version = d.forms.get_version(d.scope, form.id, sent.version)

    sent
    |> Support.submission_view()
    |> Map.merge(%{fields: Support.fields_view(version.fields), notice: Support.outside_notice()})
  end
end
