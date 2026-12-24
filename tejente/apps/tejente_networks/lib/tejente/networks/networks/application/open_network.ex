defmodule Tejente.Networks.Networks.Application.OpenNetwork do
  @moduledoc """
  OR3–OR5: with registration open, a signed-in person creates a network of their own, which they administer and
  whose AI is paid with their OpenRouter key. No permission is asked for: being open is what allows it.

  `input`: `actor`, `id` and `name` of the network, `actor_id` and `member_name` of the person in it, `secret` (the
  key) and `test`, a function of the key as in `SaveNetworkAiKey`, called outside any transaction and only once
  the rest is right. The network, its administrator, the demand of a key (AIK6) and the key are stored together.

  Errors: `:registration_closed`; `:already_has_network`, one per person among those born this way that exist;
  `:no_room`, past the maximum of the instance; `:account_not_eligible` for a platform account (AUTH21);
  `{:invalid, module, field}`; `{:already_exists, Network, id}`; and `{:test_failed, reason}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.AdminLog.Domain, as: AdminLog
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.{NewNetwork, Registrations}
  alias Tejente.Networks.Networks.Domain.{Expiry, Network}
  alias Tejente.Networks.Settings.Domain.{AiKey, Settings}

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, user_id} <- person(input),
         {:ok, id, name} <- checked(input, user_id, deps),
         {:ok, member} <- member(input, user_id, id.value),
         {:ok, plain} <- key(input[:secret]),
         :ok <- tested(input.test, plain) do
      born = Network.open(id, name, user_id)
      deps.transaction.run(fn -> create(born, member, plain, deps) end)
    end
  end

  @doc "Whether `run/2` would take `id` and `name` from `actor` now, without writing anything."
  @spec check(map(), map()) :: :ok | {:error, term()}
  def check(input, deps \\ deps()) do
    with {:ok, user_id} <- person(input),
         {:ok, _id, _name} <- checked(input, user_id, deps),
         do: :ok
  end

  @doc "Whether `actor` could create a network now, whatever it is called. A platform account is told later."
  @spec available(map(), map()) :: :ok | {:error, term()}
  def available(input, deps \\ deps()) do
    with {:ok, user_id} <- person(input), do: room(user_id, deps)
  end

  defp person(%{actor: %{kind: :user, id: id}}) when is_binary(id), do: {:ok, id}
  defp person(_input), do: {:error, {:forbidden, :user}}

  defp checked(input, user_id, deps) do
    with :ok <- room(user_id, deps), do: NewNetwork.parse(input, deps)
  end

  defp room(user_id, deps) do
    if Registrations.open?(deps) do
      networks = Registrations.networks(deps)

      cond do
        Enum.any?(networks, &(&1.opened_by == user_id)) -> {:error, :already_has_network}
        Registrations.full?(deps, networks) -> {:error, :no_room}
        true -> :ok
      end
    else
      {:error, :registration_closed}
    end
  end

  defp member(input, user_id, network) do
    fields = %{
      user_id: user_id,
      network_id: network,
      actor_id: input[:actor_id],
      kind: :person,
      roles: [Membership.admin_role()],
      admin: true
    }

    with {:ok, member} <- Membership.new(fields) do
      case Membership.name(input[:member_name]) do
        {:ok, name} -> {:ok, %{member | name: name}}
        {:error, _} -> {:error, {:invalid, Membership, :member_name}}
      end
    end
  end

  defp key(secret) do
    with :error <- AiKey.parse(secret), do: {:error, {:invalid, __MODULE__, :secret}}
  end

  defp tested(test, plain) do
    case test.(fn -> plain end) do
      :ok -> :ok
      {:error, reason} -> {:error, {:test_failed, reason}}
    end
  end

  # the test took its time: everything is asked again, holding the lock of the account (AUTH21) and then the one
  # of the count, so two at once neither pass the maximum nor give a person two
  defp create({network, events}, member, plain, deps) do
    :ok = deps.account_lock.lock(member.user_id)
    :ok = Registrations.lock(deps)

    with :ok <- eligible(member.user_id, deps),
         :ok <- room(member.user_id, deps),
         :ok <- NewNetwork.absent(deps, network.id),
         :ok <- NewNetwork.save(deps, network, events, Settings.new(network.id.value, %{})),
         :ok <- deps.repository.require_ai_key(network.id, true),
         :ok <- expiry(network.id.value, deps),
         :ok <- deps.memberships.save(member),
         :ok <- save_key(network.id.value, plain, deps),
         :ok <- log(member, deps),
         do: {:ok, Network.summary(network)}
  end

  defp eligible(user_id, deps) do
    if deps.platform_accounts.platform?(user_id),
      do: {:error, :account_not_eligible},
      else: :ok
  end

  # OR12: the date is that of the days there are now; changing them later does not move it
  defp expiry(network, deps) do
    case deps.registration.get().days do
      0 -> :ok
      days -> deps.expiries.save(Expiry.after_days(network, days, deps.clock.utc_now()))
    end
  end

  defp save_key(network, plain, deps) do
    encrypted = deps.ai_key_cipher.encrypt(network, plain)
    deps.ai_keys.save(AiKey.new(network, plain, encrypted, deps.clock.utc_now()))
  end

  defp log(member, deps) do
    AdminLog.record(deps, member.network_id, %{
      at: deps.clock.utc_now(),
      event: "member.added",
      by: member.actor_id,
      on: member.actor_id,
      detail: %{
        "kind" => "person",
        "roles" => member.roles,
        "admin" => true,
        "origin" => "open_registration"
      }
    })
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
