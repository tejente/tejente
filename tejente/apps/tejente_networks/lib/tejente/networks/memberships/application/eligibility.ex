defmodule Tejente.Networks.Memberships.Application.Eligibility do
  @moduledoc """
  AUTH21: whether an account may become a member. The caller holds the lock of the account. The error says
  nothing about why: a network admin must not learn that an address is a platform account.
  """

  @spec check(map(), String.t()) :: :ok | {:error, :account_not_eligible}
  def check(deps, user_id) do
    if deps.platform_accounts.platform?(user_id),
      do: {:error, :account_not_eligible},
      else: :ok
  end
end
