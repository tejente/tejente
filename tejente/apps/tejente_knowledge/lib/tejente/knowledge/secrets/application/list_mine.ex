defmodule Tejente.Knowledge.Secrets.Application.ListMine do
  @moduledoc """
  OS32: what a person has sent and asked for together, newest first, in pages: state, subject, dates and the
  other person's address. No link, token or content. `cmd`: `owner_user_id`, `limit` (1-100, default 20) and
  `cursor`. Returns `%{secrets, total, next_cursor}`.
  """
  alias Tejente.Knowledge.Secrets.Domain.{Secret, SecretRequest}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, %{owner_user_id: user_id} = cmd) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      limit = limit!(cmd[:limit])
      before = cursor!(cmd[:cursor])
      now = Context.now(d)

      sent =
        for %{owner_user_id: ^user_id} = s <- d.secrets.list(d.scope, actor.id),
            do: item(s, "send", Secret.state(s, now))

      asked =
        for r <- d.secret_requests.list(d.scope, actor.id, user_id),
            do: item(r, "request", SecretRequest.state(r, now))

      all = Enum.sort_by(sent ++ asked, &position/1, :desc)

      {shown, more} =
        all
        |> Enum.filter(&(before == nil or position(&1) < before))
        |> Enum.split(limit)

      %{
        secrets: shown,
        total: length(all),
        next_cursor: if(more != [], do: encode(List.last(shown)))
      }
    end)
  end

  defp item(stored, kind, state) do
    stored
    |> Map.take([:subject, :recipient_email, :created_at, :expires_at])
    |> Map.merge(%{secret_id: stored.id, kind: kind, state: state})
  end

  defp position(item), do: {DateTime.to_unix(item.created_at, :microsecond), item.secret_id}

  defp limit!(nil), do: @default
  defp limit!(n) when is_integer(n) and n >= 1 and n <= @max, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit must be between 1 and #{@max}")

  defp encode(item) do
    {stamp, id} = position(item)
    Base.url_encode64("#{stamp} #{id}", padding: false)
  end

  defp cursor!(nil), do: nil

  defp cursor!(cursor) do
    with true <- is_binary(cursor),
         {:ok, text} <- Base.url_decode64(cursor, padding: false),
         [stamp, id] <- String.split(text, " ", parts: 2),
         {stamp, ""} <- Integer.parse(stamp) do
      {stamp, id}
    else
      _ -> Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")
    end
  end
end
