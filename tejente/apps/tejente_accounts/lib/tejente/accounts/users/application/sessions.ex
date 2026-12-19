defmodule Tejente.Accounts.Users.Application.Sessions do
  @moduledoc false
  # What the session use cases share: how long each kind of session lives, and which token is whose.
  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Accounts.Users.Domain.SessionToken

  @session "session"
  @change "password_change"
  @recovery "password_recovery"
  @recovery_minutes 60
  @change_minutes 60
  @temporary_days 7

  def session, do: @session
  def change, do: @change
  def recovery, do: @recovery

  @doc "A recovery link lasts an hour (PWR2)."
  def recovery_minutes, do: @recovery_minutes

  @doc "Recovery links created after this instant are valid."
  def recovery_since(now), do: DateTime.add(now, -@recovery_minutes, :minute)

  @doc "Days a temporary password can be used to sign in (AUTH12)."
  def temporary_days, do: @temporary_days

  @doc "Sessions created after this instant are valid."
  def session_since(now), do: DateTime.add(now, -Roles.session_validity_days(), :day)

  @doc "The restricted session of the forced change lasts an hour."
  def change_since(now), do: DateTime.add(now, -@change_minutes, :minute)

  @doc "The hash of the token the person holds, or nil when they hold none we know."
  def hash(token) do
    case SessionToken.hash(token) do
      {:ok, hash} -> hash
      :error -> nil
    end
  end
end
