defmodule Tejente.Accounts.LegalTexts.Application.PublishLegalTexts do
  @moduledoc """
  LT2-LT5: publishes the legal texts of the instance. Only a person with `accounts.legal_texts.manage`: there is no
  API to change them.

  `input`: `actor`, `based_on` (the number in force when the writing started, 0 with none) and the fields of
  `Publication`.

  `{:ok, {:published, publication}}`; `{:ok, {:unchanged, publication}}` when the one in force already says it;
  `{:error, {:stale, number}}` when `number` was published meanwhile, also at the same time;
  `{:error, {:invalid_fields, problems}}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.LegalTexts.Application.Permissions
  alias Tejente.Accounts.LegalTexts.Domain.Publication
  alias Tejente.Shared.{Actor, Authorization}

  @permission Permissions.fetch!("accounts.legal_texts.manage")

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, user_id} <- person(input[:actor]),
         {:ok, content} <- Publication.draft(input),
         do: publish(deps, content, user_id, input[:based_on])
  end

  defp person(actor) do
    case {Authorization.authorize(actor, @permission), actor} do
      {:ok, %Actor{kind: :user, id: id}} -> {:ok, id}
      _ -> {:error, {:forbidden, @permission}}
    end
  end

  # no lock: the numbers only grow, so whoever writes at the same time takes the number first or finds it taken
  defp publish(deps, content, user_id, based_on) do
    current = deps.repository.latest()
    number = if current, do: current.number, else: 0

    cond do
      based_on != number -> {:error, {:stale, number}}
      current && Publication.same?(current, content) -> {:ok, {:unchanged, current}}
      true -> add(deps, Publication.new(content, number + 1, user_id, deps.clock.utc_now()))
    end
  end

  defp add(deps, publication) do
    case deps.repository.insert(publication) do
      :ok -> {:ok, {:published, publication}}
      {:error, :taken} -> {:error, {:stale, publication.number}}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.LegalTexts)
end
