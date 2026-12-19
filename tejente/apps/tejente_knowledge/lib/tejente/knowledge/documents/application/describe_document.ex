defmodule Tejente.Knowledge.Documents.Application.DescribeDocument do
  @moduledoc """
  A document the actor may see, with its versions and downloads and without its content, so
  nothing is recorded: for the screen and the e-mail notice. `cmd`: `document_id`.
  """
  alias Tejente.Knowledge.Documents.Application.Access
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      {document, viewer} = Access.visible!(d, actor, cmd.document_id)

      document
      |> Access.present(viewer, Access.key(opts))
      |> Map.merge(%{
        versions: document.versions,
        downloads: document.downloads,
        can_manage: Tejente.Knowledge.Documents.Domain.Document.manages?(document, viewer),
        owner: Context.must_area(d, document.area).owner
      })
    end)
  end
end
