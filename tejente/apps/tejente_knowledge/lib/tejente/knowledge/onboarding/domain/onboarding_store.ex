defmodule Tejente.Knowledge.Onboarding.Domain.OnboardingStore do
  @moduledoc """
  What each person of a network answered to the guide (ADR-130): when they first read it and when they first
  declined it. A repeated write keeps the first date.
  """
  alias Tejente.Knowledge.Onboarding.Domain.Rule
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @callback get(Scope.t(), actor :: String.t()) :: Rule.choice()
  @callback mark_read(Tx.t(), actor :: String.t(), DateTime.t()) :: :ok
  @callback mark_declined(Tx.t(), actor :: String.t(), DateTime.t()) :: :ok
end
