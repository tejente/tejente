defmodule Tejente.Networks.Networks.Application.OpenNetwork do
  @moduledoc """
  OR3–OR5, OR17: with registration open, a signed-in person creates a network of their own, which they administer
  and whose AI is paid as the instance says (OR16): with their OpenRouter key, or with a credit of the instance.
  No permission is asked for: being open is what allows it.

  `input`: `actor`, `id` and `name` of the network, `actor_id` and `member_name` of the person in it and, when the
  visitor pays, `secret` (the key) and `test`, a function of the key as in `SaveNetworkAiKey`, called outside any
  transaction and only once the rest is right. With `first_area`, a description, the network is born with one
  area (ON41). The network, its administrator, the demand of a key (AIK6) and the
  key or the credit (AIK7) are stored together. Who pays is read again under the lock that stores them.

  Errors: `:registration_closed`; `:already_has_network`, one per person among those born this way that exist;
  `:no_room`, past the maximum of the instance or, with credit, its monthly cap; `:key_required` when the visitor
  pays and no key was sent; `:account_not_eligible` for a platform account (AUTH21); `{:invalid, module, field}`;
  `{:already_exists, Network, id}`; and `{:test_failed, reason}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.AdminLog.Domain, as: AdminLog
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.{NewNetwork, Registrations}
  alias Tejente.Networks.Networks.Domain.{Expiry, Network}
  alias Tejente.Networks.Settings.Domain.{AiCredit, AiKey, Settings}

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, user_id} <- person(input),
         {:ok, id, name} <- checked(input, user_id, deps),
         {:ok, member} <- member(input, user_id, id.value),
         {:ok, plain} <- paid(input, deps) do
      {network, _} = born = Network.open(id, name, user_id)
      settings = first_settings(network, input[:first_area])
      deps.transaction.run(fn -> create(born, settings, member, plain, deps) end)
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

  # OR17: the key of the visitor, tested, or nil when there is none to keep
  defp paid(input, deps) do
    case {payment(deps), input[:secret]} do
      {:instance_credit, _} -> {:ok, nil}
      {:visitor_key, nil} -> {:error, :key_required}
      {:visitor_key, secret} -> tested_key(input, secret, deps)
    end
  end

  defp tested_key(input, secret, deps) do
    case AiKey.parse(secret) do
      {:ok, plain} -> tested(input.test, plain, deps)
      :error -> {:error, {:invalid, __MODULE__, :secret}}
    end
  end

  # a key that fails does not stand in the way of who by then needs none
  defp tested(test, plain, deps) do
    case test.(fn -> plain end) do
      :ok ->
        {:ok, plain}

      {:error, reason} ->
        case payment(deps) do
          :instance_credit -> {:ok, nil}
          :visitor_key -> {:error, {:test_failed, reason}}
        end
    end
  end

  defp payment(deps), do: deps.registration.get().ai_payment

  # the test took its time: everything is asked again, holding the lock of the account (AUTH21) and then the one
  # of the count, so two at once neither pass the maximum nor give a person two
  defp create({network, events}, settings, member, plain, deps) do
    :ok = deps.account_lock.lock(member.user_id)
    :ok = Registrations.lock(deps)

    with :ok <- eligible(member.user_id, deps),
         :ok <- room(member.user_id, deps),
         :ok <- NewNetwork.absent(deps, network.id),
         registration = deps.registration.get(),
         :ok <- payable(registration.ai_payment, plain),
         :ok <- NewNetwork.save(deps, network, events, settings),
         :ok <- deps.repository.require_ai_key(network.id, true),
         :ok <- expiry(network.id.value, deps),
         :ok <- deps.memberships.save(member),
         :ok <- pay(registration, network.id.value, plain, deps),
         :ok <- log(member, deps),
         do: {:ok, Network.summary(network)}
  end

  defp first_settings(network, description) do
    network.id.value |> Settings.new(%{}) |> Settings.with_first_area(description)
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

  # the visitor pays, and the mode changed after the page asked for no key
  defp payable(:visitor_key, nil), do: {:error, :key_required}
  defp payable(_payment, _plain), do: :ok

  defp pay(%{ai_payment: :visitor_key}, network, plain, deps) do
    encrypted = deps.ai_key_cipher.encrypt(network, plain)
    deps.ai_keys.save(AiKey.new(network, plain, encrypted, deps.clock.utc_now()))
  end

  # the key that may have been typed is not kept
  defp pay(%{ai_payment: :instance_credit} = registration, network, _plain, deps) do
    deps.ai_credits.save(%AiCredit{
      network_id: network,
      credit_usd: registration.ai_credit_usd,
      granted_at: deps.clock.utc_now()
    })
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
