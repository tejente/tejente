defmodule Tejente.Accounts.Users.Application.FindLocale do
  @moduledoc """
  I18N1: the language the signed-in person chose, for the web edge to resolve the language of a request.
  Only a user reads their own: any other actor gets `nil`. `input`: `actor`. Returns `{:ok, locale | nil}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    with %Actor{kind: :user, id: id} <- input[:actor],
         {:ok, user_id} <- UserId.new(id) do
      {:ok, deps.repository.locale(user_id)}
    else
      _ -> {:ok, nil}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
