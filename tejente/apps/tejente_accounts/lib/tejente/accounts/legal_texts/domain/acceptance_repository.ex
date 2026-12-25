defmodule Tejente.Accounts.LegalTexts.Domain.AcceptanceRepository do
  @moduledoc """
  The acceptances of the legal texts (LT11): they are only added. `platform_roles` are the configured roles: an
  account that holds one is a platform account (AUTH21), which is asked nothing and counted apart.
  """
  alias Tejente.Accounts.LegalTexts.Domain.Acceptance

  @doc """
  Keeps it, unless the account already has one for that publication (or, with no number, for that hash): the
  first one stays, also when both are written at the same time.
  """
  @callback add(Acceptance.t()) :: :ok
  @callback find(user_id :: String.t(), number :: pos_integer()) :: Acceptance.t() | nil
  @doc "The newest one of an account."
  @callback latest(user_id :: String.t()) :: Acceptance.t() | nil

  @doc "The publication in force, if the account exists, is not a platform one and has not accepted it; else nil."
  @callback pending(user_id :: String.t(), platform_roles :: [String.t()]) :: pos_integer() | nil

  @doc "How many accounts have accepted publication `number` and how many have not, platform accounts apart."
  @callback totals(number :: pos_integer(), platform_roles :: [String.t()]) ::
              %{accepted: non_neg_integer(), pending: non_neg_integer()}
end
