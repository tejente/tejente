defmodule Tejente.Knowledge.Ingest.Application.ListImports do
  @moduledoc """
  list_imports (web only, WB10): the documents the caller sent, newest first, with what each import has
  produced so far. Read-only. Only the caller's own jobs are listed.

  `cmd`: `limit` (1–100, default 10) and `cursor`. Returns `{:ok, %{imports: [job], total, next_cursor}}`
  (PG2, PG4): `total` counts all of them, `next_cursor` is there while there is more and holds the sort key
  of the last import shown. Each job carries `id`, `area`,
  `location`, `status`, `counts`, `error`, `created_at`, `finished_at`. `counts.joined` (IN22), there when
  some repetitions were joined, is left out when the caller can no longer read the document.
  """
  alias Tejente.Knowledge.Documents.Application.Source
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 10
  @max 100
  @fields [:id, :area, :location, :status, :counts, :error, :created_at, :finished_at]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd) end)

  defp list(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = limit!(cmd[:limit])
    from = cursor!(cmd[:cursor])

    matching =
      d.imports.all(d.scope)
      |> Enum.filter(&(&1.actor == actor.id and Context.can_see_area?(d, actor, &1.area)))
      |> Enum.sort_by(&key/1, :desc)

    {shown, more} =
      matching |> Enum.filter(&(is_nil(from) or key(&1) < from)) |> Enum.split(limit)

    result = %{imports: Enum.map(shown, &present(d, actor, &1)), total: length(matching)}

    if more == [],
      do: result,
      else: Map.put(result, :next_cursor, shown |> List.last() |> key() |> encode())
  end

  defp present(d, actor, job) do
    shown = Map.take(job, @fields)

    if Map.has_key?(job.counts, :joined) and is_binary(job.document_id) and
         not Source.readable?(d, actor, job.document_id),
       do: %{shown | counts: Map.delete(job.counts, :joined)},
       else: shown
  end

  # Newest first.
  defp key(job), do: {DateTime.to_unix(job.created_at, :microsecond), job.id}

  defp limit!(nil), do: @default
  defp limit!(n) when is_integer(n) and n >= 1 and n <= @max, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit must be between 1 and #{@max}")

  defp encode(key), do: Base.url_encode64(:erlang.term_to_binary({:import, key}), padding: false)

  defp cursor!(nil), do: nil

  defp cursor!(cursor) do
    with true <- is_binary(cursor),
         {:ok, bin} <- Base.url_decode64(cursor, padding: false),
         {:import, {stamp, id} = key} when is_integer(stamp) and is_binary(id) <- safe_term(bin) do
      key
    else
      _ -> Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")
    end
  end

  defp safe_term(bin) do
    :erlang.binary_to_term(bin, [:safe])
  rescue
    ArgumentError -> :error
  end
end
