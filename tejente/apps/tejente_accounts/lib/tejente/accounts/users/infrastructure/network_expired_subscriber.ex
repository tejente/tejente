defmodule Tejente.Accounts.Users.Infrastructure.NetworkExpiredSubscriber do
  @moduledoc """
  OR15: when a network born from open registration ends, the account that created it goes too, unless something else
  needs it (`DeleteAccount`). Delivered at least once: repeating it changes nothing.
  """
  use Tejente.Shared.EventSubscriber

  alias Tejente.Accounts.Users.Application.DeleteAccount
  alias Tejente.NetworksContracts.NetworkExpired
  alias Tejente.Shared.Actor

  @impl true
  def name, do: "accounts.network_expired"

  @impl true
  def subscribed_to, do: [NetworkExpired]

  @impl true
  def handle(%NetworkExpired{opened_by: user_id}) do
    with {:ok, _} <- DeleteAccount.run(%{actor: Actor.system(), user_id: user_id}), do: :ok
  end
end
