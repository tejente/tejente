defmodule Tejente.Accounts.Users.Infrastructure.Pbkdf2PasswordHasher do
  @moduledoc """
  `PasswordHasher` with PBKDF2-HMAC-SHA512 from OTP `:crypto` (no NIF dependency).
  Format: `$pbkdf2-sha512$<iterations>$<salt>$<hash>` (base64). Iterations come from
  config (210_000 by default, OWASP 2023; tests use fewer):

      config :tejente_accounts, Tejente.Accounts.Users.Infrastructure.Pbkdf2PasswordHasher, iterations: 1_000

  Swap for argon2/bcrypt adapters by implementing the same port.
  """
  @behaviour Tejente.Accounts.Users.Domain.PasswordHasher

  @length 64

  @impl true
  def hash(plain) do
    salt = :crypto.strong_rand_bytes(16)
    n = iterations()
    "$pbkdf2-sha512$#{n}$#{Base.encode64(salt)}$#{Base.encode64(derive(plain, salt, n))}"
  end

  @impl true
  def verify(plain, "$pbkdf2-sha512$" <> rest) do
    with [n, salt, expected] <- String.split(rest, "$"),
         {n, ""} <- Integer.parse(n),
         {:ok, salt} <- Base.decode64(salt),
         {:ok, expected} <- Base.decode64(expected),
         true <- byte_size(expected) == @length do
      :crypto.hash_equals(derive(plain, salt, n), expected)
    else
      _ -> false
    end
  end

  def verify(_plain, _hashed), do: false

  @impl true
  def no_user_verify do
    _ = derive("no user", "constant salt", iterations())
    false
  end

  defp derive(plain, salt, n), do: :crypto.pbkdf2_hmac(:sha512, plain, salt, n, @length)

  defp iterations,
    do:
      :tejente_accounts
      |> Application.get_env(__MODULE__, [])
      |> Keyword.get(:iterations, 210_000)
end
