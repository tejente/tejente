defmodule Tejente.Knowledge.Secrets.Application.ExpireSecrets do
  @moduledoc "OS10: background process that destroys the content of the secrets past their date."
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
    expired = for secret <- d.secrets.due(tx, now), destroy(d, tx, secret, now), do: secret.id
    :ok = d.secrets.purge_pins(tx, DateTime.add(now, -@pin_window, :second))
    %{expired: expired}
  end

  defp destroy(d, tx, secret, now) do
    case d.secrets.close(tx, secret.id, :expired, now) do
      :ok -> Support.log(d, tx, secret, :expired, Context.scheduler().id) == :ok
      _ -> false
    end
  end
end
