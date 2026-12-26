defmodule TejenteWeb.PlatformAccounts do
  @moduledoc """
  The adapter of `Tejente.Networks.Memberships.Domain.PlatformAccounts`: `accounts` says whether the
  account holds a role (AUTH21).
  """
  @behaviour Tejente.Networks.Memberships.Domain.PlatformAccounts

  alias Tejente.Accounts.Users.Application.CheckPlatformAccount
  alias Tejente.Shared.Actor

  @impl true
  def platform?(user_id) do
    {:ok, platform?} = CheckPlatformAccount.run(%{actor: Actor.system(), user_id: user_id})
    platform?
  end
end
