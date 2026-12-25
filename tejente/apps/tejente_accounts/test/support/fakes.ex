defmodule Tejente.Accounts.Test.InMemoryUserRepository do
  @moduledoc "In-memory `UserRepository` (process dictionary: async-safe)."
  @behaviour Tejente.Accounts.Users.Domain.UserRepository

  @impl true
  def search_many(ids), do: ids |> Enum.map(&search/1) |> Enum.reject(&is_nil/1)
  @key {__MODULE__, :users}

  @impl true
  def save(user) do
    users = Process.get(@key, %{})

    if Enum.any?(users, fn {id, u} -> u.email == user.email and id != user.id.value end) do
      {:error, {:email_taken, user.email.value}}
    else
      # as the real one: the roles of a user that exists are written by `save_roles/1` only
      stored =
        case users[user.id.value] do
          nil -> user
          %{roles: roles} -> %{user | roles: roles}
        end

      Process.put(@key, Map.put(users, user.id.value, stored))
      :ok
    end
  end

  @impl true
  def save_roles(user) do
    users = Process.get(@key, %{})

    with %{} = stored <- users[user.id.value],
         do: Process.put(@key, Map.put(users, user.id.value, %{stored | roles: user.roles}))

    :ok
  end

  @impl true
  def search(id), do: Map.get(Process.get(@key, %{}), id.value)

  def all, do: Process.get(@key, %{})

  @impl true
  def delete(user) do
    Process.put(@key, Map.delete(Process.get(@key, %{}), user.id.value))
    :ok
  end

  @impl true
  def search_by_email(email),
    do: Process.get(@key, %{}) |> Map.values() |> Enum.find(&(&1.email == email))

  @logins {__MODULE__, :logins}

  @impl true
  def record_login(id, at) do
    Process.put(@logins, Map.put(Process.get(@logins, %{}), id.value, at))
    :ok
  end

  @locales {__MODULE__, :locales}

  @impl true
  def set_locale(id, locale) do
    Process.put(@locales, Map.put(Process.get(@locales, %{}), id.value, locale))
    :ok
  end

  @impl true
  def locale(id), do: Map.get(Process.get(@locales, %{}), id.value)

  @impl true
  def login_info(ids) do
    for id <- ids, search(id) != nil, into: %{} do
      {id.value, %{last_login_at: Map.get(Process.get(@logins, %{}), id.value), created_at: nil}}
    end
  end
end

defmodule Tejente.Accounts.Test.InMemorySessionTokenRepository do
  @moduledoc "In-memory `SessionTokenRepository`."
  @behaviour Tejente.Accounts.Users.Domain.SessionTokenRepository
  @key {__MODULE__, :tokens}

  @impl true
  def insert(session) do
    Process.put(@key, Map.put(Process.get(@key, %{}), session.token_hash, session))
    :ok
  end

  @impl true
  def user_id(hash, context, valid_since) do
    case Map.get(Process.get(@key, %{}), hash) do
      %{context: ^context, user_id: id, inserted_at: at} ->
        if DateTime.compare(at, valid_since) == :gt, do: id

      _ ->
        nil
    end
  end

  @impl true
  def delete(hash) do
    Process.put(@key, Map.delete(Process.get(@key, %{}), hash))
    :ok
  end

  @impl true
  def list(user_id, context, valid_since) do
    Process.get(@key, %{})
    |> Map.values()
    |> Enum.filter(
      &(&1.user_id == user_id and &1.context == context and
          DateTime.compare(&1.inserted_at, valid_since) == :gt)
    )
    |> Enum.sort_by(& &1.inserted_at, {:desc, DateTime})
  end

  @impl true
  def delete_for_user(user_id, hash) do
    case Map.get(Process.get(@key, %{}), hash) do
      %{user_id: ^user_id} -> delete(hash)
      _ -> {:error, :not_found}
    end
  end

  @impl true
  def delete_context(user_id, context) do
    kept =
      Process.get(@key, %{})
      |> Enum.reject(fn {_hash, s} -> s.user_id == user_id and s.context == context end)
      |> Map.new()

    Process.put(@key, kept)
    :ok
  end

  @doc "Every session held, for tests that look at what is stored."
  def all, do: Process.get(@key, %{}) |> Map.values()

  @impl true
  def delete_all(user_id, except) do
    kept =
      Process.get(@key, %{})
      |> Enum.reject(fn {hash, s} -> s.user_id == user_id and hash != except end)
      |> Map.new()

    Process.put(@key, kept)
    :ok
  end
end

defmodule Tejente.Accounts.Test.InMemoryApiKeyRepository do
  @moduledoc "In-memory `ApiKeyRepository`."
  @behaviour Tejente.Accounts.ApiKeys.Domain.ApiKeyRepository
  @key {__MODULE__, :keys}

  @impl true
  def save(key) do
    Process.put(@key, Map.put(Process.get(@key, %{}), key.id.value, key))
    :ok
  end

  @impl true
  def search(id), do: Map.get(Process.get(@key, %{}), id.value)

  @impl true
  def search_by_prefix(prefix),
    do: Process.get(@key, %{}) |> Map.values() |> Enum.find(&(&1.prefix == prefix))

  @impl true
  def list_by_owner(owner_id, network) do
    Process.get(@key, %{})
    |> Map.values()
    |> Enum.filter(&(&1.owner_id == owner_id and (is_nil(network) or &1.network_id == network)))
  end

  @impl true
  def list_by_network(network) do
    Process.get(@key, %{}) |> Map.values() |> Enum.filter(&(&1.network_id == network))
  end

  @impl true
  def list_available(network, owner_ids) do
    Process.get(@key, %{})
    |> Map.values()
    |> Enum.filter(
      &(&1.network_id == network and &1.owner_id in owner_ids and &1.available_for_handoffs)
    )
    |> Enum.sort_by(& &1.name.value)
  end

  @impl true
  def touch(id, at) do
    Process.put(@key, Map.update!(Process.get(@key, %{}), id.value, &%{&1 | last_used_at: at}))
    :ok
  end
end

defmodule Tejente.Accounts.Test.PlainHasher do
  @moduledoc "Instant `PasswordHasher` for unit tests."
  @behaviour Tejente.Accounts.Users.Domain.PasswordHasher

  @impl true
  def hash(plain), do: "plain:" <> plain
  @impl true
  def verify(plain, hashed), do: hashed == "plain:" <> plain
  @impl true
  def no_user_verify, do: false
end

defmodule Tejente.Accounts.Test.InMemoryLoginThrottle do
  @moduledoc "In-memory `LoginThrottle` (process dictionary: async-safe)."
  @behaviour Tejente.Accounts.Users.Domain.LoginThrottle
  @key {__MODULE__, :failures}

  @impl true
  def record_failure(key, now) do
    Process.put(@key, Map.update(Process.get(@key, %{}), key, [now], &(&1 ++ [now])))
    :ok
  end

  @impl true
  def recent_failures(key, since) do
    Process.get(@key, %{})
    |> Map.get(key, [])
    |> Enum.filter(&(DateTime.compare(&1, since) == :gt))
  end

  @impl true
  def clear(key) do
    Process.put(@key, Map.delete(Process.get(@key, %{}), key))
    :ok
  end
end

defmodule Tejente.Accounts.Test.InMemoryRecoveryRequestLog do
  @moduledoc "In-memory `RecoveryRequestLog` (process dictionary: async-safe)."
  @behaviour Tejente.Accounts.Users.Domain.RecoveryRequestLog
  @key {__MODULE__, :requests}

  @impl true
  def record(email, ip_hash, now) do
    Process.put(@key, Process.get(@key, []) ++ [%{email: email, ip_hash: ip_hash, at: now}])
    :ok
  end

  @impl true
  def count(field, value, since) do
    Process.get(@key, [])
    |> Enum.count(
      &(Map.fetch!(&1, field_key(field)) == value and DateTime.compare(&1.at, since) == :gt)
    )
  end

  defp field_key(:email), do: :email
  defp field_key(:ip_hash), do: :ip_hash
end

defmodule Tejente.Accounts.Test.InMemoryLoginCodeRepository do
  @moduledoc "In-memory `LoginCodeRepository` (process dictionary: async-safe)."
  @behaviour Tejente.Accounts.Users.Domain.LoginCodeRepository
  @key {__MODULE__, :codes}

  @impl true
  def next_id, do: Tejente.Accounts.Test.Generators.random_uuid()

  @impl true
  def insert(code) do
    Process.put(
      @key,
      Process.get(@key, %{}) |> Map.put(code.id, Map.merge(code, %{attempts: 0, used_at: nil}))
    )

    :ok
  end

  @impl true
  def count(field, value, since) do
    Process.get(@key, %{})
    |> Map.values()
    |> Enum.count(
      &(Map.fetch!(&1, field) == value and DateTime.compare(&1.inserted_at, since) == :gt)
    )
  end

  @impl true
  def claim_attempt(id, now, max) do
    codes = Process.get(@key, %{})

    case Map.get(codes, id) do
      %{user_id: user_id, used_at: nil, attempts: attempts, expires_at: expires_at} = code
      when not is_nil(user_id) and attempts < max ->
        if DateTime.compare(expires_at, now) == :gt do
          claimed = %{code | attempts: attempts + 1}
          Process.put(@key, Map.put(codes, id, claimed))
          {:ok, claimed}
        else
          :error
        end

      _ ->
        :error
    end
  end

  @impl true
  def mark_used(id, now) do
    codes = Process.get(@key, %{})

    case Map.get(codes, id) do
      %{used_at: nil} = code ->
        Process.put(@key, Map.put(codes, id, %{code | used_at: now}))
        :ok

      _ ->
        :error
    end
  end

  @doc "Every code row held, for tests that look at what is stored."
  def all, do: Process.get(@key, %{}) |> Map.values()
end

defmodule Tejente.Accounts.Test.InMemoryEmailCodeRepository do
  @moduledoc "In-memory `EmailCodeRepository` (process dictionary: async-safe)."
  @behaviour Tejente.Accounts.Users.Domain.EmailCodeRepository
  @key {__MODULE__, :codes}

  @impl true
  def next_id, do: Tejente.Accounts.Test.Generators.random_uuid()

  @impl true
  def insert(code) do
    Process.put(
      @key,
      Process.get(@key, %{}) |> Map.put(code.id, Map.merge(code, %{attempts: 0, used_at: nil}))
    )

    :ok
  end

  @impl true
  def count(field, value, since) do
    all()
    |> Enum.count(
      &(Map.fetch!(&1, field) == value and DateTime.compare(&1.inserted_at, since) == :gt)
    )
  end

  @impl true
  def claim_attempt(id, now, max) do
    codes = Process.get(@key, %{})

    case Map.get(codes, id) do
      %{used_at: nil, attempts: attempts, expires_at: expires_at} = code when attempts < max ->
        if DateTime.compare(expires_at, now) == :gt do
          claimed = %{code | attempts: attempts + 1}
          Process.put(@key, Map.put(codes, id, claimed))
          {:ok, claimed}
        else
          :error
        end

      _ ->
        :error
    end
  end

  @impl true
  def mark_used(id, now) do
    codes = Process.get(@key, %{})

    case Map.get(codes, id) do
      %{used_at: nil} = code ->
        Process.put(@key, Map.put(codes, id, %{code | used_at: now}))
        :ok

      _ ->
        :error
    end
  end

  @doc "Every code row held, for tests that look at what is stored."
  def all, do: Process.get(@key, %{}) |> Map.values()
end

defmodule Tejente.Accounts.Test.SpyHasher do
  @moduledoc "A `PasswordHasher` that says when it was asked to do anything."
  @behaviour Tejente.Accounts.Users.Domain.PasswordHasher

  @impl true
  def hash(plain) do
    send(self(), :hashed_or_verified)
    "plain:" <> plain
  end

  @impl true
  def verify(plain, hashed) do
    send(self(), :hashed_or_verified)
    hashed == "plain:" <> plain
  end

  @impl true
  def no_user_verify do
    send(self(), :hashed_or_verified)
    false
  end
end

defmodule Tejente.Accounts.Test.FixedGenerator do
  @moduledoc "A `PasswordGenerator` that hands out a known sequence, so tests can name the password."
  @behaviour Tejente.Accounts.Users.Domain.PasswordGenerator
  @key {__MODULE__, :n}

  @passwords ~w(tilo-marea-cobre-faro-427 roble-nube-trigo-cala-083 hierro-salvia-lino-brasa-291 arena-pozo-vela-moho-775)

  @impl true
  def generate do
    n = Process.get(@key, 0)
    Process.put(@key, n + 1)
    Enum.at(@passwords, rem(n, length(@passwords)))
  end

  def first, do: hd(@passwords)
end

defmodule Tejente.Accounts.Test.Clock do
  @moduledoc "Clock frozen per test process: `set/1`, `advance/2`."
  @behaviour Tejente.Shared.Clock
  @key {__MODULE__, :now}

  @impl true
  def utc_now, do: Process.get(@key, ~U[2026-12-04 10:00:00.000000Z])

  def set(now), do: Process.put(@key, now)
  def advance(amount, unit), do: set(DateTime.add(utc_now(), amount, unit))
end

defmodule Tejente.Accounts.Test.InMemoryAccountLock do
  @moduledoc "Records which accounts were locked, per test process."
  @behaviour Tejente.Accounts.Users.Domain.AccountLock

  @impl true
  def lock(user_id) do
    Process.put(__MODULE__, locked() ++ [user_id])
    :ok
  end

  def locked, do: Process.get(__MODULE__, [])
end

defmodule Tejente.Accounts.Test.InMemoryNetworkMemberships do
  @moduledoc "No account is in a network unless the test says so with `join/1`."
  @behaviour Tejente.Accounts.Users.Domain.NetworkMemberships

  @impl true
  def member?(user_id) do
    true = user_id in Tejente.Accounts.Test.InMemoryAccountLock.locked()
    user_id in Process.get(__MODULE__, [])
  end

  def join(user_id), do: Process.put(__MODULE__, [user_id | Process.get(__MODULE__, [])])
end

defmodule Tejente.Accounts.Test.InMemoryAccountConnections do
  @moduledoc "Records whose connections were deleted."
  @behaviour Tejente.Accounts.Users.Domain.AccountConnections

  @impl true
  def delete_all(user_id) do
    Process.put(__MODULE__, [user_id | deleted()])
    :ok
  end

  def deleted, do: Process.get(__MODULE__, [])
end

defmodule Tejente.Accounts.Test.Deps do
  @moduledoc "In-memory adapters for use case tests."
  alias Tejente.Accounts.Test

  def users(overrides \\ %{}) do
    Map.merge(
      %{
        repository: Test.InMemoryUserRepository,
        session_tokens: Test.InMemorySessionTokenRepository,
        password_hasher: Test.PlainHasher,
        password_generator: Test.FixedGenerator,
        login_throttle: Test.InMemoryLoginThrottle,
        recovery_requests: Test.InMemoryRecoveryRequestLog,
        login_codes: Test.InMemoryLoginCodeRepository,
        email_codes: Test.InMemoryEmailCodeRepository,
        event_bus: Tejente.EventBus.InMemory,
        transaction: Tejente.Shared.InMemoryTransaction,
        clock: Test.Clock,
        account_lock: Test.InMemoryAccountLock,
        network_memberships: Test.InMemoryNetworkMemberships,
        connections: Test.InMemoryAccountConnections,
        acceptances: Test.InMemoryRegistrationAcceptances
      },
      overrides
    )
  end

  def api_keys(overrides \\ %{}) do
    Map.merge(
      %{
        repository: Test.InMemoryApiKeyRepository,
        users: Test.InMemoryUserRepository,
        event_bus: Tejente.EventBus.InMemory,
        transaction: Tejente.Shared.InMemoryTransaction,
        clock: Test.Clock
      },
      overrides
    )
  end
end

defmodule Tejente.Accounts.Test.Mothers do
  @moduledoc "Builders for the Accounts context."
  alias Tejente.Accounts.Test.{Deps, Generators}
  alias Tejente.Accounts.Users.Application.{GrantRole, RegisterUser}

  def password, do: "correct horse battery"
  def email, do: String.downcase("user-#{Generators.random_text(6, 12)}@example.com")

  def register_input(attrs \\ []),
    do:
      Map.merge(
        %{id: Generators.random_uuid(), email: email(), password: password()},
        Map.new(attrs)
      )

  @doc "Registers a user with `roles` through the use cases. Returns the input."
  def registered_user(roles \\ [], deps \\ Deps.users()) do
    input = register_input()
    :ok = RegisterUser.run(input, deps)

    for role <- roles,
        do:
          :ok =
            GrantRole.run(
              %{user_id: input.id, role: role, actor: Tejente.Shared.Actor.system()},
              deps
            )

    input
  end
end

defmodule Tejente.Accounts.Test.InMemoryPublicationRepository do
  @moduledoc "In-memory `PublicationRepository` (process dictionary: async-safe)."
  @behaviour Tejente.Accounts.LegalTexts.Domain.PublicationRepository
  @key {__MODULE__, :publications}

  @impl true
  def latest, do: all() |> List.first()

  @impl true
  def find(number), do: Enum.find(all(), &(&1.number == number))

  @impl true
  def history, do: Enum.map(all(), &Map.take(&1, [:number, :published_by, :published_at]))

  @impl true
  def insert(publication) do
    if find(publication.number) do
      {:error, :taken}
    else
      Process.put(@key, Enum.sort_by([publication | all()], & &1.number, :desc))
      :ok
    end
  end

  defp all, do: Process.get(@key, [])
end

defmodule Tejente.Accounts.Test.InMemoryAcceptanceRepository do
  @moduledoc """
  In-memory `AcceptanceRepository` (process dictionary: async-safe). It reads the accounts and the publications
  of the other in-memory adapters, as the real one joins their tables.
  """
  @behaviour Tejente.Accounts.LegalTexts.Domain.AcceptanceRepository

  alias Tejente.Accounts.Test.{InMemoryPublicationRepository, InMemoryUserRepository}

  @key {__MODULE__, :acceptances}

  @impl true
  def add(acceptance) do
    unless Enum.any?(all(), &same?(&1, acceptance)),
      do: Process.put(@key, all() ++ [acceptance])

    :ok
  end

  defp same?(kept, new),
    do:
      kept.user_id == new.user_id and kept.number == new.number and
        (new.number != nil or kept.hash == new.hash)

  @impl true
  def find(user_id, number),
    do: Enum.find(all(), &(&1.user_id == user_id and &1.number == number))

  @impl true
  def latest(user_id) do
    all()
    |> Enum.filter(&(&1.user_id == user_id))
    |> Enum.max_by(& &1.accepted_at, DateTime, fn -> nil end)
  end

  @impl true
  def pending(user_id, platform_roles) do
    with %{number: number} <- InMemoryPublicationRepository.latest(),
         true <- Enum.any?(people(platform_roles), &(&1 == user_id)),
         nil <- find(user_id, number) do
      number
    else
      _ -> nil
    end
  end

  @impl true
  def totals(number, platform_roles) do
    people = people(platform_roles)
    accepted = Enum.count(people, &find(&1, number))
    %{accepted: accepted, pending: length(people) - accepted}
  end

  defp people(platform_roles) do
    for {id, user} <- InMemoryUserRepository.all(),
        not Enum.any?(user.roles, &(&1 in platform_roles)),
        do: id
  end

  defp all, do: Process.get(@key, [])
end

defmodule Tejente.Accounts.Test.InMemoryRegistrationAcceptances do
  @moduledoc "In-memory `LegalAcceptances`: keeps what `RegisterUser` records."
  @behaviour Tejente.Accounts.Users.Domain.LegalAcceptances

  @impl true
  def record(user_id, shown, at) do
    send(self(), {:acceptance, user_id, shown, at})
    :ok
  end
end
