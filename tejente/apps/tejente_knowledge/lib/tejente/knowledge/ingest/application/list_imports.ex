defmodule Tejente.Knowledge.Ingest.Application.ListImports do
  @moduledoc """
  list_imports (web only, WB10): the documents the caller sent, newest first, with what each import has
  produced so far. Read-only. Only the caller's own jobs are listed.

  `cmd`: `limit` (1–50, default 10). Returns `{:ok, %{imports: [job]}}`; each job carries `id`, `area`,
  `location`, `status`, `counts`, `error`, `created_at`, `finished_at`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd) end)

  defp list(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = cmd[:limit] || 10

    if not is_integer(limit) or limit < 1 or limit > 50,
      do: Context.fail!(:invalid_input, "limit must be between 1 and 50")

    jobs =
      d.imports.recent(d.scope, 200)
      |> Enum.filter(&(&1.actor == actor.id and Context.can_see_area?(d, actor, &1.area)))
      |> Enum.take(limit)
      |> Enum.map(
        &Map.take(&1, [:id, :area, :location, :status, :counts, :error, :created_at, :finished_at])
      )

    %{imports: jobs}
  end
end
