defmodule Tejente.Networks.Test.InMemoryNetworkRepository do
  @moduledoc "In-memory `NetworkRepository` (process dictionary: async-safe)."
  @behaviour Tejente.Networks.Networks.Domain.NetworkRepository
  @key {__MODULE__, :networks}

  @impl true
  def save(network) do
    networks = Process.get(@key, %{})

    # as the database: a save never touches the end of the onboarding nor the demanded key of one that exists
    network =
      case networks[network.id.value] do
        nil ->
          network

        stored ->
          kept =
            Map.take(stored, [:onboarding_ended_at, :own_ai_key_required, :origin, :opened_by])

          struct!(network, kept)
      end

    Process.put(@key, Map.put(networks, network.id.value, network))
    # as the database: the date of the first save
    if !networks[network.id.value],
      do: Process.put({@key, :created, network.id.value}, DateTime.utc_now())

    :ok
  end

  @impl true
  def created_at(id), do: Process.get({@key, :created, id.value})

  @impl true
  def require_ai_key(id, required) do
    network = %{search(id) | own_ai_key_required: required}
    Process.put(@key, Map.put(Process.get(@key), id.value, network))
    :ok
  end

  @impl true
  def end_onboarding(id, at) do
    with %{onboarding_ended_at: nil} = network <- search(id) do
      Process.put(
        @key,
        Map.put(Process.get(@key), id.value, %{network | onboarding_ended_at: at})
      )
    end

    :ok
  end

  @impl true
  def search(id) do
    if reservation(id), do: nil, else: Map.get(Process.get(@key, %{}), id.value)
  end

  @impl true
  def taken?(id), do: Map.has_key?(Process.get(@key, %{}), id.value) or reservation(id) != nil

  @impl true
  def reserve(id, _name, job) do
    if taken?(id) do
      :taken
    else
      Process.put({@key, :reserved, id.value}, job)
      :ok
    end
  end

  @impl true
  def release(id, job) do
    if reservation(id) == job, do: Process.delete({@key, :reserved, id.value})
    :ok
  end

  @impl true
  def materialize(id, job, fields) do
    if reservation(id) == job do
      Process.delete({@key, :reserved, id.value})
      {network, _events} = Tejente.Networks.Networks.Domain.Network.create(id, fields.name)
      :ok = save(network)
    else
      :lost
    end
  end

  defp reservation(id), do: Process.get({@key, :reserved, id.value})

  @impl true
  def lock(id), do: search(id)

  @impl true
  def list, do: @key |> Process.get(%{}) |> Map.values() |> Enum.sort_by(& &1.id.value)
end

defmodule Tejente.Networks.Test.InMemoryRegistration do
  @moduledoc "In-memory `RegistrationRepository`."
  @behaviour Tejente.Networks.Networks.Domain.RegistrationRepository

  @impl true
  def get, do: Process.get(__MODULE__, %Tejente.Networks.Networks.Domain.Registration{})

  @impl true
  def save(registration) do
    Process.put(__MODULE__, registration)
    :ok
  end
end

defmodule Tejente.Networks.Test.InMemoryExpiries do
  @moduledoc "In-memory `ExpiryRepository`."
  @behaviour Tejente.Networks.Networks.Domain.ExpiryRepository

  @impl true
  def get(network), do: all()[network]

  @impl true
  def list, do: all() |> Map.values() |> Enum.sort_by(& &1.network_id)

  @impl true
  def save(expiry), do: put(Map.put(all(), expiry.network_id, expiry))

  @impl true
  def delete(network), do: put(Map.delete(all(), network))

  defp all, do: Process.get(__MODULE__, %{})

  defp put(expiries) do
    Process.put(__MODULE__, expiries)
    :ok
  end
end

defmodule Tejente.Networks.Test.ExpiryNotifier do
  @moduledoc "Sends each notice to the test; `answer/1` says what the mail does (a value or a function)."
  @behaviour Tejente.Networks.Networks.Domain.ExpiryNotifier

  @impl true
  def notify(notice) do
    send(self(), {:notice, notice})

    case Process.get(__MODULE__, :ok) do
      fun when is_function(fun) -> fun.()
      answer -> answer
    end
  end

  def answer(answer), do: Process.put(__MODULE__, answer)
end

defmodule Tejente.Networks.Test.RegistrationConditions do
  @moduledoc "Nothing is missing unless the test says so with `missing/1`."
  @behaviour Tejente.Networks.Networks.Domain.RegistrationConditions

  @impl true
  def missing, do: Process.get(__MODULE__, [])

  def missing(what), do: Process.put(__MODULE__, what)
end

defmodule Tejente.Networks.Test.InMemoryMembershipRepository do
  @moduledoc "In-memory `MembershipRepository`."
  @behaviour Tejente.Networks.Memberships.Domain.MembershipRepository
  @key {__MODULE__, :memberships}

  @impl true
  def save(m) do
    Process.put(@key, Process.get(@key, []) ++ [m])
    :ok
  end

  @impl true
  def search(user_id, network_id),
    do: Enum.find(all(), &(&1.user_id == user_id and &1.network_id == network_id))

  @impl true
  def search_actor(network_id, actor_id),
    do: Enum.find(all(), &(&1.network_id == network_id and &1.actor_id == actor_id))

  @impl true
  def list(network_id), do: Enum.filter(all(), &(&1.network_id == network_id))

  @impl true
  def list_for_user(user_id), do: Enum.filter(all(), &(&1.user_id == user_id))

  @impl true
  def networks_with_admin,
    do: all() |> Enum.filter(& &1.admin) |> Enum.map(& &1.network_id) |> Enum.uniq()

  @impl true
  def update(m) do
    if search(m.user_id, m.network_id) do
      Process.put(
        @key,
        Enum.map(
          all(),
          &if(&1.user_id == m.user_id and &1.network_id == m.network_id, do: m, else: &1)
        )
      )

      :ok
    else
      {:error, :not_found}
    end
  end

  @impl true
  def set_wake(network_id, user_id, wake) do
    case search(user_id, network_id) do
      nil -> {:error, :not_found}
      m -> update(%{m | wake_on_handoff: wake})
    end
  end

  @impl true
  def list_locked(network_id), do: list(network_id)

  @impl true
  def delete(network_id, user_id) do
    if search(user_id, network_id) do
      Process.put(
        @key,
        Enum.reject(all(), &(&1.user_id == user_id and &1.network_id == network_id))
      )

      :ok
    else
      {:error, :not_found}
    end
  end

  @impl true
  def reserve_actor(network_id, actor_id) do
    Process.put({__MODULE__, :reserved}, MapSet.put(reserved(), {network_id, actor_id}))
    :ok
  end

  @impl true
  def actor_reserved?(network_id, actor_id),
    do: MapSet.member?(reserved(), {network_id, actor_id})

  defp reserved, do: Process.get({__MODULE__, :reserved}, MapSet.new())

  @impl true
  def awaiting(network_id),
    do: Process.get({__MODULE__, :awaiting, network_id}, [])

  @impl true
  def remove_awaiting(network_id, actor_id) do
    kept = Enum.reject(awaiting(network_id), &(&1.actor_id == actor_id))
    Process.put({__MODULE__, :awaiting, network_id}, kept)
    :ok
  end

  @impl true
  def update_awaiting_email(network_id, actor_id, email) do
    changed =
      Enum.map(awaiting(network_id), fn
        %{actor_id: ^actor_id} = member -> %{member | email: email}
        member -> member
      end)

    Process.put({__MODULE__, :awaiting, network_id}, changed)
    :ok
  end

  def put_awaiting(network_id, members),
    do: Process.put({__MODULE__, :awaiting, network_id}, members)

  @impl true
  def delete_all(network_id) do
    Process.put(@key, Enum.reject(all(), &(&1.network_id == network_id)))

    put_history(
      Map.reject(stored_history(), fn {_id, entry} -> entry.network_id == network_id end)
    )

    :ok
  end

  @impl true
  def record_assignment(entry) do
    if entry[:request_id] && assignment_request(entry.network_id, entry.request_id) do
      {:error, :duplicate_request}
    else
      id = map_size(stored_history()) + 1
      put_history(Map.put(stored_history(), id, Map.put(entry, :id, id)))
      :ok
    end
  end

  @impl true
  def assignment_request(network_id, request_id) do
    Enum.find_value(stored_history(), fn {_id, entry} ->
      (entry.network_id == network_id and entry[:request_id] == request_id) && entry
    end)
  end

  @impl true
  def assignment_history(network_id, filters \\ []) do
    stored_history()
    |> Enum.sort_by(fn {id, _} -> id end, :desc)
    |> Enum.map(&elem(&1, 1))
    |> Enum.filter(fn entry ->
      entry.network_id == network_id and
        (is_nil(filters[:actor_id]) or entry.actor_id == filters[:actor_id]) and
        (is_nil(filters[:role_id]) or entry.role_id == filters[:role_id])
    end)
    |> then(&if(filters[:limit], do: Enum.take(&1, filters[:limit]), else: &1))
  end

  defp stored_history, do: Process.get({__MODULE__, :assignment_history}, %{})
  defp put_history(map), do: Process.put({__MODULE__, :assignment_history}, map)

  defp all, do: Process.get(@key, [])
end

defmodule Tejente.Networks.Test.InMemoryAdminLog do
  @moduledoc "In-memory `AdminLogRepository`."
  @behaviour Tejente.Networks.AdminLog.Domain.AdminLogRepository
  @key {__MODULE__, :entries}

  @impl true
  def record(entry) do
    source = entry.source_id

    if is_nil(source) or
         not Enum.any?(all(), &(&1.network_id == entry.network_id and &1.source_id == source)) do
      Process.put(@key, [Map.put(entry, :id, length(all()) + 1) | all()])
    end

    :ok
  end

  @impl true
  def get(network_id, id), do: Enum.find(all(), &(&1.network_id == network_id and &1.id == id))

  @impl true
  def list(network_id, filters) do
    network_id
    |> matching(filters)
    |> Enum.sort(&(not older?(&1, &2)))
    |> Enum.take(filters[:limit])
  end

  @impl true
  def count(network_id, filters), do: length(matching(network_id, filters))

  defp matching(network_id, filters) do
    Enum.filter(all(), fn e ->
      e.network_id == network_id and Enum.all?(filters, &matches?(e, &1))
    end)
  end

  defp matches?(_e, {:limit, _}), do: true
  defp matches?(_e, {_filter, nil}), do: true
  defp matches?(e, {:actor_id, actor}), do: actor in [e.by, e.on]
  defp matches?(e, {:event, event}), do: e.event == event
  defp matches?(e, {:from, at}), do: DateTime.compare(e.at, at) != :lt
  defp matches?(e, {:until, at}), do: DateTime.compare(e.at, at) != :gt
  defp matches?(e, {:before, mark}), do: older?(e, mark)

  defp older?(a, b) do
    case DateTime.compare(a.at, b.at) do
      :eq -> a.id < b.id
      order -> order == :lt
    end
  end

  defp all, do: Process.get(@key, [])
end

defmodule Tejente.Networks.Test.InMemoryInvitationRepository do
  @moduledoc "In-memory `InvitationRepository`."
  @behaviour Tejente.Networks.Memberships.Domain.InvitationRepository
  @key {__MODULE__, :invitations}

  @impl true
  def save(i) do
    Process.put(@key, [i | all()])
    :ok
  end

  @impl true
  def update(i) do
    if Enum.any?(all(), &(&1.id == i.id)) do
      Process.put(@key, Enum.map(all(), &if(&1.id == i.id, do: i, else: &1)))
      :ok
    else
      {:error, :not_found}
    end
  end

  @impl true
  def search_by_hash(hash), do: Enum.find(all(), &(&1.token_hash == hash))

  @impl true
  def get(network_id, id), do: Enum.find(all(), &(&1.id == id and &1.network_id == network_id))

  @impl true
  def list(network_id), do: Enum.filter(all(), &(&1.network_id == network_id))

  @impl true
  def get_locked(hash), do: search_by_hash(hash)

  @impl true
  def delete_all(network_id) do
    Process.put(@key, Enum.reject(all(), &(&1.network_id == network_id)))
    :ok
  end

  defp all, do: Process.get(@key, [])
end

defmodule Tejente.Networks.Test.InMemorySettingsRepository do
  @moduledoc "In-memory `SettingsRepository`."
  @behaviour Tejente.Networks.Settings.Domain.SettingsRepository
  @key {__MODULE__, :settings}

  @impl true
  def save(settings) do
    Process.put(@key, Map.put(Process.get(@key, %{}), settings.network_id, settings))
    :ok
  end

  @impl true
  def search(network_id), do: Map.get(Process.get(@key, %{}), network_id)

  @impl true
  def update_if_version(settings, expected) do
    case search(settings.network_id) do
      %{version: ^expected} = current ->
        save(%{
          current
          | areas: settings.areas,
            retired_area_ids: settings.retired_area_ids,
            version: expected + 1
        })

      _ ->
        {:error, :stale_settings}
    end
  end

  @impl true
  def update_sharing(network_id, flags) do
    if current = search(network_id), do: save(struct!(current, flags))
    :ok
  end

  @impl true
  def update_network_settings(network_id, changes) do
    if current = search(network_id), do: save(struct!(current, changes))
    :ok
  end

  @impl true
  def delete(network_id) do
    Process.put(@key, Map.delete(Process.get(@key, %{}), network_id))
    :ok
  end
end

defmodule Tejente.Networks.Test.InMemoryMailSettingsRepository do
  @moduledoc "In-memory `MailSettingsRepository`."
  @behaviour Tejente.Networks.Settings.Domain.MailSettingsRepository
  @key {__MODULE__, :mail}

  @impl true
  def get(network_id), do: Map.get(all(), network_id)

  @impl true
  def list, do: Map.values(all())

  @impl true
  def save(settings), do: put(Map.put(all(), settings.network_id, settings))

  @impl true
  def delete(network_id), do: put(Map.delete(all(), network_id))

  @impl true
  def mark_failed(network_id, revision, at, reason),
    do: update(network_id, revision, &%{&1 | failed_at: at, failure: reason})

  @impl true
  def clear_failure(network_id, revision),
    do: update(network_id, revision, &%{&1 | failed_at: nil, failure: nil})

  defp update(network_id, revision, fun) do
    case get(network_id) do
      %{updated_at: ^revision} = settings -> save(fun.(settings))
      _ -> :ok
    end
  end

  defp all, do: Process.get(@key, %{})

  defp put(map) do
    Process.put(@key, map)
    :ok
  end
end

defmodule Tejente.Networks.Test.InMemoryAiKeyRepository do
  @moduledoc "In-memory `AiKeyRepository`."
  @behaviour Tejente.Networks.Settings.Domain.AiKeyRepository
  @key {__MODULE__, :ai_keys}

  @impl true
  def networks, do: Map.keys(all())

  @impl true
  def failing, do: for({id, %{failure: failure}} <- all(), failure != nil, do: id)

  @impl true
  def get(network_id), do: Map.get(all(), network_id)

  @impl true
  def save(key), do: put(Map.put(all(), key.network_id, key))

  @impl true
  def delete(network_id), do: put(Map.delete(all(), network_id))

  @impl true
  def mark_failed(network_id, revision, at, reason),
    do: update(network_id, revision, &%{&1 | failed_at: at, failure: reason})

  @impl true
  def clear_failure(network_id, revision),
    do: update(network_id, revision, &%{&1 | failed_at: nil, failure: nil})

  defp update(network_id, revision, fun) do
    case get(network_id) do
      %{updated_at: ^revision} = key -> save(fun.(key))
      _ -> :ok
    end
  end

  defp all, do: Process.get(@key, %{})

  defp put(map) do
    Process.put(@key, map)
    :ok
  end
end

defmodule Tejente.Networks.Test.InMemoryAiCreditRepository do
  @moduledoc "In-memory `AiCreditRepository`."
  @behaviour Tejente.Networks.Settings.Domain.AiCreditRepository

  @impl true
  def get(network_id), do: Map.get(all(), network_id)

  @impl true
  def list, do: all() |> Map.values() |> Enum.sort_by(& &1.network_id)

  @impl true
  def save(credit), do: put(Map.put(all(), credit.network_id, credit))

  @impl true
  def delete(network_id), do: put(Map.delete(all(), network_id))

  defp all, do: Process.get(__MODULE__, %{})

  defp put(credits) do
    Process.put(__MODULE__, credits)
    :ok
  end
end

defmodule Tejente.Networks.Test.FakeMailCipher do
  @moduledoc "Reversible stand-in: keeps the tie to the network and can be told the key changed."
  @behaviour Tejente.Networks.Settings.Domain.MailSecretCipher

  @impl true
  def encrypt(network_id, plain), do: "#{key()}|#{network_id}|" <> String.reverse(plain)

  @impl true
  def decrypt(network_id, box) do
    prefix = "#{key()}|#{network_id}|"

    if String.starts_with?(box, prefix),
      do: {:ok, box |> String.replace_prefix(prefix, "") |> String.reverse()},
      else: :error
  end

  def change_key, do: Process.put(__MODULE__, "other")
  defp key, do: Process.get(__MODULE__, "key")
end

defmodule Tejente.Networks.Test.InMemoryRoleRepository do
  @moduledoc "In-memory `RoleRepository`."
  @behaviour Tejente.Networks.Roles.Domain.RoleRepository
  @key {__MODULE__, :roles}

  @impl true
  def save(role) do
    if get(role.network_id, role.id) do
      {:error, {:already_exists, Tejente.Networks.Roles.Domain.Role, role.id}}
    else
      Process.put(@key, [role | all()])
      :ok
    end
  end

  @impl true
  def update(role) do
    if get(role.network_id, role.id) do
      Process.put(
        @key,
        Enum.map(
          all(),
          &if(&1.network_id == role.network_id and &1.id == role.id, do: role, else: &1)
        )
      )

      :ok
    else
      {:error, :not_found}
    end
  end

  @impl true
  def get(network_id, id), do: Enum.find(all(), &(&1.network_id == network_id and &1.id == id))

  @impl true
  def get_locked(network_id, id), do: get(network_id, id)

  @impl true
  def list(network_id),
    do: all() |> Enum.filter(&(&1.network_id == network_id)) |> Enum.sort_by(& &1.name)

  @impl true
  def delete(network_id, id) do
    if get(network_id, id) do
      Process.put(@key, Enum.reject(all(), &(&1.network_id == network_id and &1.id == id)))

      put(
        :cells,
        Map.reject(stored(:cells), fn {{n, r, _}, _} -> n == network_id and r == id end)
      )

      :ok
    else
      {:error, :not_found}
    end
  end

  @impl true
  def delete_all(network_id) do
    Process.put(@key, Enum.reject(all(), &(&1.network_id == network_id)))
    put(:cells, Map.reject(stored(:cells), fn {{n, _, _}, _} -> n == network_id end))
    put(:visibility, Map.reject(stored(:visibility), fn {{n, _}, _} -> n == network_id end))
    put(:history, Map.reject(stored(:history), fn {_, e} -> e.network_id == network_id end))
    :ok
  end

  @impl true
  def cells(network_id),
    do: for({{^network_id, r, a}, level} <- stored(:cells), into: %{}, do: {{r, a}, level})

  @impl true
  def put_cell(network_id, role_id, area_id, level),
    do: put_value(:cells, {network_id, role_id, area_id}, level)

  @impl true
  def visibility(network_id),
    do: for({{^network_id, a}, v} <- stored(:visibility), into: %{}, do: {a, v})

  @impl true
  def put_visibility(network_id, area_id, value),
    do: put_value(:visibility, {network_id, area_id}, value)

  @impl true
  def record(entry) do
    if entry.request_id && request(entry.network_id, entry.request_id) do
      {:error, :duplicate_request}
    else
      put_value(:history, map_size(stored(:history)), entry)
    end
  end

  @impl true
  def request(network_id, request_id),
    do:
      Enum.find_value(stored(:history), fn {_, e} ->
        (e.network_id == network_id and e.request_id == request_id) && e
      end)

  @impl true
  def history(network_id, role_id, limit) do
    stored(:history)
    |> Enum.sort_by(&elem(&1, 0), :desc)
    |> Enum.map(&elem(&1, 1))
    |> Enum.filter(&(&1.network_id == network_id and &1.role_id == role_id))
    |> Enum.take(limit)
  end

  defp stored(kind), do: Process.get({__MODULE__, kind}, %{})
  defp put(kind, map), do: Process.put({__MODULE__, kind}, map)

  defp put_value(kind, key, nil) do
    put(kind, Map.delete(stored(kind), key))
    :ok
  end

  defp put_value(kind, key, value) do
    put(kind, Map.put(stored(kind), key, value))
    :ok
  end

  defp all, do: Process.get(@key, [])
end

defmodule Tejente.Networks.Test.AiSpend do
  @moduledoc "In-memory `AiSpend`: nothing was spent unless the test says so (process dictionary)."
  @behaviour Tejente.Networks.Networks.Domain.AiSpend

  @impl true
  def month_spent(month) do
    case Process.get(__MODULE__, %{}) do
      :unavailable -> :unavailable
      months -> {:ok, Map.get(months, month, Decimal.new(0))}
    end
  end

  def spent(month, usd) do
    months = Process.get(__MODULE__, %{})
    Process.put(__MODULE__, Map.put(months, month, Decimal.new(usd)))
  end

  def unavailable, do: Process.put(__MODULE__, :unavailable)
end

defmodule Tejente.Networks.Test.FixedClock do
  @moduledoc "A clock a test moves: `advance_days/1` (process dictionary, async-safe)."
  @behaviour Tejente.Shared.Clock

  @impl true
  def utc_now,
    do: DateTime.add(~U[2026-12-12 10:00:00Z], Process.get({__MODULE__, :days}, 0) * 86_400)

  def advance_days(days),
    do: Process.put({__MODULE__, :days}, Process.get({__MODULE__, :days}, 0) + days)
end

defmodule Tejente.Networks.Test.AreaValidator do
  @moduledoc "Accepts every area list, unless the test says otherwise with `reject_areas/1`."
  @behaviour Tejente.Networks.Settings.Domain.AreaConfigValidator

  @impl true
  def validate(_areas), do: Process.get({__MODULE__, :reject}, :ok)

  def reject_areas(problems), do: Process.put({__MODULE__, :reject}, {:error, problems})
end

defmodule Tejente.Networks.Test.InMemoryAccountLock do
  @moduledoc "Records which accounts were locked, per test process."
  @behaviour Tejente.Networks.Memberships.Domain.AccountLock

  @impl true
  def lock(user_id) do
    Process.put(__MODULE__, locked() ++ [user_id])
    :ok
  end

  def locked, do: Process.get(__MODULE__, [])
end

defmodule Tejente.Networks.Test.InMemoryPlatformAccounts do
  @moduledoc "No account is a platform one unless the test says so with `mark/1`."
  @behaviour Tejente.Networks.Memberships.Domain.PlatformAccounts

  @impl true
  def platform?(user_id) do
    true = user_id in Tejente.Networks.Test.InMemoryAccountLock.locked()
    user_id in Process.get(__MODULE__, [])
  end

  def mark(user_id), do: Process.put(__MODULE__, [user_id | Process.get(__MODULE__, [])])
end

defmodule Tejente.Networks.Test.Deps do
  @moduledoc "In-memory ports of the networks use cases."
  def networks,
    do: %{
      repository: Tejente.Networks.Test.InMemoryNetworkRepository,
      registration: Tejente.Networks.Test.InMemoryRegistration,
      registration_conditions: Tejente.Networks.Test.RegistrationConditions,
      ai_spend: Tejente.Networks.Test.AiSpend,
      expiries: Tejente.Networks.Test.InMemoryExpiries,
      expiry_notifier: Tejente.Networks.Test.ExpiryNotifier,
      memberships: Tejente.Networks.Test.InMemoryMembershipRepository,
      invitations: Tejente.Networks.Test.InMemoryInvitationRepository,
      admin_log: Tejente.Networks.Test.InMemoryAdminLog,
      clock: Tejente.Networks.Test.FixedClock,
      area_validator: Tejente.Networks.Test.AreaValidator,
      account_lock: Tejente.Networks.Test.InMemoryAccountLock,
      platform_accounts: Tejente.Networks.Test.InMemoryPlatformAccounts,
      settings: Tejente.Networks.Test.InMemorySettingsRepository,
      roles: Tejente.Networks.Test.InMemoryRoleRepository,
      mail_settings: Tejente.Networks.Test.InMemoryMailSettingsRepository,
      mail_cipher: Tejente.Networks.Test.FakeMailCipher,
      ai_keys: Tejente.Networks.Test.InMemoryAiKeyRepository,
      ai_credits: Tejente.Networks.Test.InMemoryAiCreditRepository,
      ai_key_cipher: Tejente.Networks.Test.FakeMailCipher,
      event_bus: Tejente.EventBus.InMemory,
      transaction: Tejente.Shared.InMemoryTransaction
    }
end

defmodule Tejente.Networks.Test.Catalog do
  @moduledoc "Puts roles in the catalog of a network, as the admin screens would have."
  alias Tejente.Networks.Roles.Domain.Role

  def seed(deps, network, ids) do
    for id <- ids, deps.roles.get(network, id) == nil do
      :ok =
        deps.roles.save(%Role{
          network_id: network,
          id: id,
          name: id |> String.replace_prefix("role:", "") |> String.replace("-", " "),
          description: nil
        })
    end

    :ok
  end
end
