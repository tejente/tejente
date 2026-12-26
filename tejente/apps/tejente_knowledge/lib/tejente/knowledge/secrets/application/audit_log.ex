defmodule Tejente.Knowledge.Secrets.Application.AuditLog do
  @moduledoc """
  OS11, OS12: the audit of the exchange, newest first, without content, in pages. A person reads what hangs
  from the secrets they sent; the administrator of the network reads all of it. `cmd`: `limit` (1-100,
  default 20) and `cursor`.

  Returns `{:ok, %{entries, total, next_cursor}}`: `next_cursor` is nil on the last page. The cursor holds the
  time and id of the last line shown; who reads is decided again on every page.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      filter = if actor[:admin] == true, do: :all, else: {:owner, actor.id}
      limit = limit!(cmd[:limit])
      page = %{limit: limit + 1, before: cursor!(cmd[:cursor])}
      {shown, more} = d.secrets.audit(d.scope, filter, page) |> Enum.split(limit)

      %{
        entries: shown,
        total: d.secrets.audit_total(d.scope, filter),
        next_cursor: if(more != [], do: encode(List.last(shown)))
      }
    end)
  end

  defp limit!(nil), do: @default
  defp limit!(n) when is_integer(n) and n >= 1 and n <= @max, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit must be between 1 and #{@max}")

  defp encode(%{at: at, id: id}),
    do: Base.url_encode64("#{DateTime.to_unix(at, :microsecond)} #{id}", padding: false)

  defp cursor!(nil), do: nil

  defp cursor!(cursor) do
    with true <- is_binary(cursor),
         {:ok, text} <- Base.url_decode64(cursor, padding: false),
         [stamp, id] <- String.split(text, " ", parts: 2),
         {stamp, ""} <- Integer.parse(stamp),
         {:ok, at} <- DateTime.from_unix(stamp, :microsecond),
         true <- String.valid?(id) and id != "" do
      {at, id}
    else
      _ -> Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")
    end
  end
end
