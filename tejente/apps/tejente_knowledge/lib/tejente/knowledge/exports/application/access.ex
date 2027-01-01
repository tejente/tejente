defmodule Tejente.Knowledge.Exports.Application.Access do
  @moduledoc false
  # Who an export is for (EX2, TN6): an administrator of the network by membership, signed in, read again on
  # each call. Never an agent key, never the instance account (it has no membership).
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @spec admin!(Deps.t(), term()) :: String.t()
  def admin!(%Deps{} = d, actor) do
    case d.administrators.find(d.scope, actor) do
      {:ok, %{actor_id: id}} ->
        id

      :error ->
        Context.fail!(
          :forbidden,
          "Only an administrator of the network, signed in on the web, may export it"
        )
    end
  end
end
