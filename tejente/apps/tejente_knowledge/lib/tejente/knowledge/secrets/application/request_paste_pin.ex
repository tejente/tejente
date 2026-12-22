defmodule Tejente.Knowledge.Secrets.Application.RequestPastePin do
  @moduledoc """
  OS23: a new PIN for the address the requester named, with the limits of `Pins`. `input`: `token` and `ip`.
  Returns `%{delivery: ...}` as `RequestPin` does.
  """
  alias Tejente.Knowledge.Secrets.Application.{Pins, Support}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input) do
    Context.run(fn ->
      # a dead link costs no hashing
      _ = Support.request!(d, d.scope, input[:token])
      new = Pins.new(input[:ip])

      Support.transaction(d, &issue!(d, &1, input, new))
    end)
  end

  defp issue!(d, tx, input, new) do
    request = Support.request!(d, tx, input[:token])

    if not request.pin_required,
      do: Context.fail!(:invalid_input, "That request has no PIN")

    %{delivery: Pins.issue!(d, tx, request, new)}
  end
end
