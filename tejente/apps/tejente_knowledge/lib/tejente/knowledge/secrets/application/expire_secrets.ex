defmodule Tejente.Knowledge.Secrets.Application.ExpireSecrets do
  @moduledoc "OS10: background process that destroys the content of the secrets past their date."
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  # the longest window a limit looks back at
  @pin_window 3600

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}) do
    Context.run(fn ->
      now = Context.now(d)

      Support.transaction(d, fn tx ->
        expired =
          for secret <- d.secrets.due(tx, now),
              d.secrets.close(tx, secret.id, :expired, now) == :ok do
            :ok = Support.log(d, tx, secret, :expired, Context.scheduler().id)
            secret.id
          end

        :ok = d.secrets.purge_pins(tx, DateTime.add(now, -@pin_window, :second))
        %{expired: expired}
      end)
    end)
  end
end
