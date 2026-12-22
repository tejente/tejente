defmodule Tejente.Knowledge.Secrets.Application.ExpireSecrets do
  @moduledoc "OS10: background process that destroys the content of the secrets, sent or requested, past their date."
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  # the longest window a limit looks back at
  @pin_window 3600

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}) do
    Context.run(fn -> Support.transaction(d, &sweep(d, &1, Context.now(d))) end)
  end

  defp sweep(d, tx, now) do
    expired =
      for store <- [d.secrets, d.secret_requests],
          item <- store.due(tx, now),
          destroy(d, tx, store, item, now),
          do: item.id

    :ok = d.secrets.purge_pins(tx, DateTime.add(now, -@pin_window, :second))
    %{expired: expired}
  end

  defp destroy(d, tx, store, item, now) do
    case store.close(tx, item.id, :expired, now) do
      :ok -> Support.log(d, tx, item, :expired, Context.scheduler().id) == :ok
      _ -> false
    end
  end
end
