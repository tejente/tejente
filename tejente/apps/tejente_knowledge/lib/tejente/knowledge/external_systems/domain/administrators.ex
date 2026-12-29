defmodule Tejente.Knowledge.ExternalSystems.Domain.Administrators do
  @moduledoc """
  The port that says whether whoever asks is, now, an administrator of the network by membership: a person
  signed in, never an agent key. It answers the id the network knows them by and the address of their account.
  """

  @callback find(scope :: term(), Tejente.Shared.Actor.t()) ::
              {:ok, %{actor_id: String.t(), email: String.t()}} | :error
end
