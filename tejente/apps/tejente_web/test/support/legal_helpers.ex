defmodule TejenteWeb.Test.LegalHelpers do
  @moduledoc "LT13: what a form that creates an account carries, and what an account has accepted."

  alias Tejente.Accounts.LegalTexts.Application.LastAcceptance
  alias Tejente.Accounts.Users.Application.FindUserIdByEmail
  alias Tejente.Shared.Actor

  @doc "The mark of the texts as a form shown now to a reader of `locale` carries it."
  def shown(locale \\ "es"), do: TejenteWeb.LegalAcceptance.mark(locale)

  @doc "The mark in the page that was rendered, or nil."
  def shown_in(html) do
    case Regex.run(~r/name="(?:user|admin)\[legal_shown\]" value="([^"]*)"/, html) do
      [_, mark] -> mark
      _ -> nil
    end
  end

  @doc "The newest acceptance of the account of `email`, or nil; `:no_account` when there is none."
  def accepted(email) do
    case FindUserIdByEmail.run(%{actor: Actor.system(), email: email}) do
      {:ok, id} ->
        {:ok, acceptance} = LastAcceptance.run(%{actor: Actor.user(id, [])})
        acceptance

      _ ->
        :no_account
    end
  end
end
