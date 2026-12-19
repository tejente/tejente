defmodule Tejente.Knowledge.Subscriptions.Application.PurgeSubscriptions do
  @moduledoc """
  purge_subscriptions: background process (ADR-012). Deletes subscriptions past their end date. Returns
  `{:ok, %{removed: n}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @spec run(Deps.t(), map()) :: {:ok, %{removed: non_neg_integer()}}
  def run(%Deps{} = d, _opts \\ %{}) do
    removed = d.uow.in_areas(d.scope, [], &d.subscriptions.remove_expired(&1, Context.now(d)))
    {:ok, %{removed: removed}}
  end
end
