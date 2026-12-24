defmodule Tejente.Accounts.Users.Application.ResetPassword do
  @moduledoc """
  AUTH15: an admin resets a lost password. The current one stops working, every session of the person is
  closed and a new temporary password comes back, **once**; the person must replace it (AUTH12).

  `input`: `actor`, `user_id`, `network` (the admin's), `networks` (every network the person belongs to,
  read by the web from `networks`) and `revoke_agents` (only recorded here: the keys and connections are
  revoked by their own use cases) and `log` (see `NetworkAdminActed.new/5`).

  What is checked here: the actor holds `reset_password`; `networks` is exactly `[network]`, so an account that
  also works in another network cannot be taken over (`{:error, {:forbidden, :user_in_other_networks}}`); and
  the account holds no instance role (any role beyond the default ones),
  `{:error, {:forbidden, :instance_account}}` (AUTH20). There is no permission that skips either limit: whoever
  cannot be reset recovers the password by mail (AUTH22).

  What is **not** checked here: that the actor administers `network`, nor that `network` and `networks` are
  true. This context does not know memberships; the caller reads both from `networks`. The network-admin rule
  is enforced by `AccountAdminRole` of `networks`, which `TejenteWeb.AccountsAdmin` asks before building the
  actor that calls this.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.{Permissions, Roles, Sessions}
  alias Tejente.Accounts.Users.Domain.User
  alias Tejente.AccountsContracts.NetworkAdminActed
  alias Tejente.Shared.Authorization

  @limited Permissions.fetch!("accounts.user.reset_password")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- authorize(input),
         {:ok, id} <- UserId.new(input[:user_id]),
         %User{} = user <- deps.repository.search(id) || {:error, {:not_found, User, id.value}},
         :ok <- not_above(user) do
      password = deps.password_generator.generate()
      hashed = deps.password_hasher.hash(password)
      now = deps.clock.utc_now()
      until = DateTime.add(now, Sessions.temporary_days(), :day)
      by = input[:actor].id
      revoked? = input[:revoke_agents] == true
      logged = logged(input, UserId.value(user.id), revoked?, now)

      deps.transaction.run(fn ->
        reset(deps, user, {hashed, until, by, revoked?}, password, logged)
      end)
    end
  end

  # for the admin log of the network the reset was done from
  defp logged(%{network: network} = input, user_id, revoked?, now) when is_binary(network) do
    [
      NetworkAdminActed.new(input.actor, "password.reset", network, input[:log] || %{}, %{
        user_id: user_id,
        detail: %{"agentsRevoked" => revoked?},
        at: now
      })
    ]
  end

  defp logged(_input, _user_id, _revoked?, _now), do: []

  defp reset(deps, user, {hashed, until, by, revoked?}, password, logged) do
    {reset, events} = User.reset_password(user, hashed, until, by, revoked?)

    with :ok <- Tejente.Shared.UseCase.save_and_publish(deps, reset, events ++ logged),
         :ok <- deps.session_tokens.delete_all(UserId.value(user.id), nil) do
      {:ok, %{temporary_password: password, valid_until: until}}
    end
  end

  defp authorize(input) do
    cond do
      not Authorization.allowed?(input[:actor], @limited) -> {:error, {:forbidden, @limited}}
      own_network_only?(input) -> :ok
      true -> {:error, {:forbidden, :user_in_other_networks}}
    end
  end

  defp not_above(user) do
    if user.roles -- Roles.default_roles() == [],
      do: :ok,
      else: {:error, {:forbidden, :instance_account}}
  end

  defp own_network_only?(input),
    do: is_binary(input[:network]) and input[:networks] == [input[:network]]

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
