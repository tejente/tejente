defmodule Tejente.Accounts.OAuth.VerifyPin do
  @moduledoc """
  OA2: the person types the PIN. `input`: `request_id` and `pin`. Returns
  `{:ok, %{user_id, email, network, client_name, scopes}}` or `{:error, :invalid_pin}`.

  Every failure is the same `:invalid_pin`: a wrong PIN, an expired one, a used one, one that ran out of
  attempts, an unknown request. Each try takes one of the 5 attempts before the PIN is looked at, atomically,
  so concurrent guesses cannot get more than 5; and the PIN works once.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.OAuth.Pin

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()

    with {:ok, id} <- uuid(input[:request_id]),
         {:ok, row} <- deps.repository.claim_attempt(id, now, Pin.max_attempts()),
         true <- Pin.valid?(input[:pin], row.salt, row.pin_hash),
         :ok <- deps.repository.mark_used(id, now) do
      {:ok,
       %{
         user_id: row.user_id,
         email: row.email,
         network: row.network_id,
         client_name: row.client_name,
         scopes: row.scopes
       }}
    else
      _ -> {:error, :invalid_pin}
    end
  end

  defp uuid(value) when is_binary(value) do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> {:ok, id}
      :error -> :error
    end
  end

  defp uuid(_value), do: :error

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
