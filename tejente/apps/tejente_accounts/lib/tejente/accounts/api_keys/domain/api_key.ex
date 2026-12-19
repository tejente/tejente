defmodule Tejente.Accounts.ApiKeys.Domain.ApiKey do
  @moduledoc """
  API key aggregate: lets an agent (script, CI, MCP client) act on behalf of its
  owner **in one network** with a subset of the owner's permissions (ADR-034).

  The client receives `ak_<prefix>_<secret>` once. Only the public `prefix` (lookup)
  and the SHA-256 of the secret are stored: the secret has 256 random bits, so a
  fast hash is enough (unlike passwords).
  """
  alias Tejente.Accounts.ApiKeys.Domain.{ApiKeyId, ApiKeyName}
  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.AccountsContracts.{ApiKeyCreated, ApiKeyRevoked, ApiKeyUpdated}

  @enforce_keys [
    :id,
    :owner_id,
    :name,
    :prefix,
    :secret_hash,
    :permissions,
    :network_id,
    :inserted_at
  ]
  defstruct [
    :id,
    :owner_id,
    :name,
    :prefix,
    :secret_hash,
    :permissions,
    :network_id,
    :expires_at,
    :revoked_at,
    :last_used_at,
    :inserted_at,
    # offered as a destination of handoffs (AU12); off unless the owner says so
    available_for_handoffs: false,
    # AK1: acts with whatever its owner may do in the network at each call; `permissions` is empty
    full: false
  ]

  @type t :: %__MODULE__{
          id: ApiKeyId.t(),
          owner_id: UserId.t(),
          name: ApiKeyName.t(),
          prefix: String.t(),
          secret_hash: binary(),
          permissions: [String.t()],
          network_id: String.t() | nil,
          full: boolean(),
          expires_at: DateTime.t() | nil,
          revoked_at: DateTime.t() | nil,
          last_used_at: DateTime.t() | nil,
          inserted_at: DateTime.t()
        }

  @doc "New random credentials: `{prefix, secret, token}` (token = `ak_<prefix>_<secret>`)."
  @spec generate_credentials() :: {String.t(), String.t(), String.t()}
  def generate_credentials do
    prefix = Base.encode32(:crypto.strong_rand_bytes(5), case: :lower, padding: false)
    secret = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    {prefix, secret, "ak_#{prefix}_#{secret}"}
  end

  @spec parse_token(term()) :: {:ok, {String.t(), String.t()}} | :error
  def parse_token("ak_" <> rest) do
    case String.split(rest, "_", parts: 2) do
      [prefix, secret] when byte_size(prefix) == 8 and secret != "" -> {:ok, {prefix, secret}}
      _ -> :error
    end
  end

  def parse_token(_token), do: :error

  @spec hash_secret(String.t()) :: binary()
  def hash_secret(secret), do: :crypto.hash(:sha256, secret)

  @spec create(map()) :: {t(), [struct()]}
  def create(%{id: %ApiKeyId{} = id, owner_id: %UserId{} = owner_id, name: %ApiKeyName{}} = attrs) do
    key =
      struct!(__MODULE__, Map.update!(attrs, :permissions, &(&1 |> Enum.uniq() |> Enum.sort())))

    event = %ApiKeyCreated{
      api_key_id: ApiKeyId.value(id),
      owner_id: UserId.value(owner_id),
      permissions: key.permissions,
      network_id: key.network_id
    }

    {key, [event]}
  end

  @doc """
  The owner changes the name, the permissions or whether it receives handoffs (AU9). The secret,
  the network and the expiry stay. No event when nothing changes.
  """
  @spec update(t(), map()) :: {t(), [struct()]}
  def update(%__MODULE__{} = key, changes) do
    # a full key stores no list: it follows its owner (AK1)
    changes = if key.full, do: Map.delete(changes, :permissions), else: changes
    next = struct!(key, Map.take(changes, [:name, :permissions, :available_for_handoffs]))
    next = %{next | permissions: next.permissions |> Enum.uniq() |> Enum.sort()}

    if next == key do
      {key, []}
    else
      event = %ApiKeyUpdated{
        api_key_id: key.id.value,
        owner_id: key.owner_id.value,
        permissions_added: next.permissions -- key.permissions,
        permissions_removed: key.permissions -- next.permissions
      }

      {next, [event]}
    end
  end

  @doc "Neither revoked nor expired."
  @spec active?(t(), DateTime.t()) :: boolean()
  def active?(%__MODULE__{} = key, %DateTime{} = now),
    do:
      is_nil(key.revoked_at) and
        (is_nil(key.expires_at) or DateTime.compare(now, key.expires_at) == :lt)

  @doc "Ownership rule: only the owner manages the key."
  @spec ensure_owner(t(), String.t() | nil) :: :ok | {:error, {:not_owner, module(), String.t()}}
  def ensure_owner(%__MODULE__{owner_id: %UserId{value: owner}}, owner), do: :ok

  def ensure_owner(%__MODULE__{id: id}, _user_id),
    do: {:error, {:not_owner, __MODULE__, id.value}}

  @doc "Revoking twice is a no-op."
  @spec revoke(t(), DateTime.t()) :: {t(), [struct()]}
  def revoke(%__MODULE__{revoked_at: %DateTime{}} = key, _now), do: {key, []}

  def revoke(%__MODULE__{} = key, %DateTime{} = now) do
    event = %ApiKeyRevoked{api_key_id: key.id.value, owner_id: key.owner_id.value}
    {%{key | revoked_at: now}, [event]}
  end

  @spec usable?(t(), String.t(), DateTime.t()) :: boolean()
  def usable?(%__MODULE__{} = key, secret, %DateTime{} = now) do
    :crypto.hash_equals(hash_secret(secret), key.secret_hash) and is_nil(key.revoked_at) and
      (is_nil(key.expires_at) or DateTime.compare(now, key.expires_at) == :lt)
  end

  @doc "Rebuilds from trusted persisted primitives. Records no events."
  @spec restore(map()) :: t()
  def restore(%{} = row) do
    struct!(
      __MODULE__,
      Map.merge(row, %{
        id: ApiKeyId.new!(row.id),
        owner_id: UserId.new!(row.owner_id),
        name: ApiKeyName.new!(row.name)
      })
    )
  end

  @spec to_primitives(t()) :: map()
  def to_primitives(%__MODULE__{} = key) do
    key
    |> Map.from_struct()
    |> Map.merge(%{
      id: key.id.value,
      owner_id: key.owner_id.value,
      name: key.name.value
    })
  end
end
