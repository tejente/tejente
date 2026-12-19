defmodule Tejente.Accounts.Users.Application.LoginPolicy do
  @moduledoc """
  AUTH18: after 8 wrong passwords for one e-mail in 10 minutes, the next attempts are refused **without
  checking the password**, with the same answer whether the account exists or not and the seconds to
  wait. A refused attempt is not a failure, so it does not extend the wait; a success clears the count.
  It counts normal and temporary passwords alike, and the wrong codes of the sign-in by e-mail code
  (`VerifyLoginCode`) the same way. The count is per e-mail, ignoring case and spaces.
  """
  @max 8
  @window_seconds 600

  @doc "The throttling key of an e-mail the person typed, or nil when there is nothing to count."
  @spec key(term()) :: String.t() | nil
  def key(email) when is_binary(email) do
    case email |> String.trim() |> String.downcase() do
      "" -> nil
      key -> key
    end
  end

  def key(_email), do: nil

  @doc "`:ok`, or `{:error, {:too_many_attempts, seconds}}`."
  @spec allow(map(), String.t() | nil, DateTime.t()) ::
          :ok | {:error, {:too_many_attempts, pos_integer()}}
  def allow(_deps, nil, _now), do: :ok

  def allow(deps, key, now) do
    since = DateTime.add(now, -@window_seconds, :second)

    case deps.login_throttle.recent_failures(key, since) do
      failures when length(failures) >= @max ->
        # it opens when the oldest of the last 8 leaves the window
        oldest = failures |> Enum.take(-@max) |> hd()
        wait = DateTime.diff(DateTime.add(oldest, @window_seconds, :second), now, :second)
        {:error, {:too_many_attempts, max(wait, 1)}}

      _ ->
        :ok
    end
  end

  @doc "Counts a wrong password or code, clears the count after a success, and gives back `result` unchanged."
  @spec settle(term(), map(), String.t() | nil, DateTime.t()) :: term()
  def settle(result, _deps, nil, _now), do: result

  def settle({:error, reason} = result, deps, key, now)
      when reason in [:invalid_credentials, :invalid_code] do
    :ok = deps.login_throttle.record_failure(key, now)
    result
  end

  def settle({status, _token} = result, deps, key, _now)
      when status in [:ok, :password_change_required] do
    :ok = deps.login_throttle.clear(key)
    result
  end

  def settle(result, _deps, _key, _now), do: result
end
