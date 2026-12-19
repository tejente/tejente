defmodule Tejente.Accounts.Users.Application.ChangeLocale do
  @moduledoc """
  I18N1: a person chooses the language of their own account. There is no `user_id` in the input: the
  account changed is the actor's, so nobody can change another's. `locale` is a language code such as
  `"en"` or `"pt-BR"`; which codes the instance supports is the web's concern, not the account's.
  `nil` clears the choice (the browser decides again). `input`: `actor`, `locale`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Shared.Actor

  @code ~r/\A[a-z]{2,3}(-[A-Za-z0-9]{2,8})*\z/

  @impl true
  def run(input, deps \\ deps()) do
    with %Actor{kind: :user, id: id} <- input[:actor],
         {:ok, locale} <- validate(input[:locale]),
         {:ok, user_id} <- UserId.new(id) do
      deps.repository.set_locale(user_id, locale)
    else
      {:error, _} = error -> error
      _ -> {:error, {:forbidden, :user}}
    end
  end

  defp validate(nil), do: {:ok, nil}

  defp validate(locale) when is_binary(locale) do
    if Regex.match?(@code, locale), do: {:ok, locale}, else: {:error, :invalid_locale}
  end

  defp validate(_), do: {:error, :invalid_locale}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
