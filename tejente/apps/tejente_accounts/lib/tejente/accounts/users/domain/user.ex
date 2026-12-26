defmodule Tejente.Accounts.Users.Domain.User do
  @moduledoc """
  User aggregate: credentials and roles. Pure: functions return `{user, events}`.
  The password arrives already hashed (the hasher is a port of the application layer).
  """
  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Domain.{Email, Role}

  alias Tejente.AccountsContracts.{
    CodeLogin,
    PasswordChanged,
    PasswordRecovered,
    PasswordReset,
    UserCreatedByAdmin,
    UserDeleted,
    UserRegistered,
    UserRoleGranted,
    UserRoleRevoked
  }

  @enforce_keys [:id, :email, :hashed_password]
  defstruct [
    :id,
    :email,
    :hashed_password,
    :temporary_until,
    :password_changed_at,
    roles: [],
    # a temporary password is in force until its owner chooses their own (AUTH12)
    must_change_password: false
  ]

  @type t :: %__MODULE__{
          id: UserId.t(),
          email: Email.t(),
          hashed_password: String.t(),
          roles: [String.t()],
          must_change_password: boolean(),
          temporary_until: DateTime.t() | nil,
          password_changed_at: DateTime.t() | nil
        }

  @spec register(UserId.t(), Email.t(), String.t(), [Role.t()]) :: {t(), [struct()]}
  def register(%UserId{} = id, %Email{} = email, hashed_password, roles \\ [])
      when is_binary(hashed_password) do
    user = %__MODULE__{
      id: id,
      email: email,
      hashed_password: hashed_password,
      roles: roles |> Enum.map(&Role.value/1) |> Enum.uniq() |> Enum.sort()
    }

    {user, [%UserRegistered{user_id: UserId.value(id)}]}
  end

  @doc """
  An account an admin creates with a temporary password (AUTH14): it must be replaced by the person's own
  before anything else, and stops working at `until`. `by` is the admin's user id.
  """
  @spec create_temporary(UserId.t(), Email.t(), String.t(), [Role.t()], DateTime.t(), String.t()) ::
          {t(), [struct()]}
  def create_temporary(%UserId{} = id, %Email{} = email, hashed, roles, %DateTime{} = until, by)
      when is_binary(hashed) and is_binary(by) do
    {user, _registered} = register(id, email, hashed, roles)

    {%{user | must_change_password: true, temporary_until: until},
     [%UserCreatedByAdmin{user_id: UserId.value(id), by: by}]}
  end

  @doc "An admin resets a lost password to a temporary one (AUTH15). Records only ids."
  @spec reset_password(t(), String.t(), DateTime.t(), String.t(), boolean()) :: {t(), [struct()]}
  def reset_password(%__MODULE__{} = user, hashed, %DateTime{} = until, by, agents_revoked?)
      when is_binary(hashed) and is_binary(by) do
    {%{user | hashed_password: hashed, must_change_password: true, temporary_until: until},
     [
       %PasswordReset{
         user_id: UserId.value(user.id),
         by: by,
         agents_revoked: agents_revoked? == true
       }
     ]}
  end

  @doc "The person chooses a password: their own, or the one that replaces a temporary one (`forced`)."
  @spec change_password(t(), String.t(), boolean(), DateTime.t()) :: {t(), [struct()]}
  def change_password(%__MODULE__{} = user, hashed, forced?, %DateTime{} = now)
      when is_binary(hashed) do
    {%{
       user
       | hashed_password: hashed,
         must_change_password: false,
         temporary_until: nil,
         password_changed_at: now
     }, [%PasswordChanged{user_id: UserId.value(user.id), forced: forced? == true}]}
  end

  @doc """
  A person who forgot their password chooses a new one through the link sent to their e-mail (PWR5). Any
  temporary password ends with it.
  """
  @spec recover_password(t(), String.t(), DateTime.t()) :: {t(), [struct()]}
  def recover_password(%__MODULE__{} = user, hashed, %DateTime{} = now) when is_binary(hashed) do
    {%{
       user
       | hashed_password: hashed,
         must_change_password: false,
         temporary_until: nil,
         password_changed_at: now
     }, [%PasswordRecovered{user_id: UserId.value(user.id)}]}
  end

  @doc """
  The person signed in with the six-digit code sent to their e-mail (CL5). Nothing about the user changes:
  it only records that it happened, with their id.
  """
  @spec sign_in_by_code(t()) :: {t(), [struct()]}
  def sign_in_by_code(%__MODULE__{} = user),
    do: {user, [%CodeLogin{user_id: UserId.value(user.id)}]}

  @doc "OR15: the account goes. What it leaves is the repository's to remove."
  @spec delete(t()) :: {t(), [struct()]}
  def delete(%__MODULE__{} = user), do: {user, [%UserDeleted{user_id: UserId.value(user.id)}]}

  @doc "Whether the temporary password can still be used to sign in."
  @spec temporary_active?(t(), DateTime.t()) :: boolean()
  def temporary_active?(%__MODULE__{must_change_password: true, temporary_until: until}, now)
      when not is_nil(until),
      do: DateTime.compare(now, until) == :lt

  def temporary_active?(_user, _now), do: false

  @doc "Granting a role the user already has is a no-op (no event)."
  @spec grant_role(t(), Role.t()) :: {t(), [struct()]}
  def grant_role(%__MODULE__{} = user, %Role{value: role}) do
    if role in user.roles do
      {user, []}
    else
      event = %UserRoleGranted{user_id: UserId.value(user.id), role: role}
      {%{user | roles: Enum.sort([role | user.roles])}, [event]}
    end
  end

  @spec revoke_role(t(), Role.t()) :: {t(), [struct()]}
  def revoke_role(%__MODULE__{} = user, %Role{value: role}) do
    if role in user.roles do
      event = %UserRoleRevoked{user_id: UserId.value(user.id), role: role}
      {%{user | roles: List.delete(user.roles, role)}, [event]}
    else
      {user, []}
    end
  end

  @doc "Rebuilds a user from trusted persisted primitives. Records no events."
  @spec restore(map()) :: t()
  def restore(%{id: id, email: email, hashed_password: hashed, roles: roles} = row) do
    %__MODULE__{
      id: UserId.new!(id),
      email: Email.new!(email),
      hashed_password: hashed,
      roles: roles,
      must_change_password: row[:must_change_password] == true,
      temporary_until: row[:temporary_until],
      password_changed_at: row[:password_changed_at]
    }
  end

  @spec to_primitives(t()) :: map()
  def to_primitives(%__MODULE__{} = user) do
    %{
      id: UserId.value(user.id),
      email: Email.value(user.email),
      hashed_password: user.hashed_password,
      roles: user.roles,
      must_change_password: user.must_change_password,
      temporary_until: user.temporary_until,
      password_changed_at: user.password_changed_at
    }
  end
end
