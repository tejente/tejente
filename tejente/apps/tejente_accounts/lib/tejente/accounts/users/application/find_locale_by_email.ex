defmodule Tejente.Accounts.Users.Application.FindLocaleByEmail do
  @moduledoc """
  I18N2: the language the owner of an e-mail chose, so the web edge writes a message to them (a recovery
  link, a code, a PIN, an invitation) in their language. Only the system actor asks (the web edge, from a
  flow that already holds the address): nobody else can probe which addresses have an account or what they
  chose. `input`: `actor`, `email`. Returns `{:ok, locale | nil}`; `nil` also when the address has no account
  or is not an e-mail.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Domain.Email
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    with %Actor{kind: :system} <- input[:actor],
         {:ok, email} <- Email.new(String.trim(to_string(input[:email]))),
         %{id: id} <- deps.repository.search_by_email(email) do
      {:ok, deps.repository.locale(id)}
    else
      _ -> {:ok, nil}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
