defmodule Tejente.Networks.Networks.Application.GetAiPayment do
  @moduledoc """
  OR16: who pays the AI of a network created now, `:visitor_key` or `:instance_credit`. Anybody may ask: the sign-up
  says it before there is an account.
  """
  use Tejente.Shared.UseCase

  @impl true
  def run(_input, deps \\ deps()), do: {:ok, deps.registration.get().ai_payment}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
