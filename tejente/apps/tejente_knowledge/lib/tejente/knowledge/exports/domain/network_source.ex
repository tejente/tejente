defmodule Tejente.Knowledge.Exports.Domain.NetworkSource do
  @moduledoc """
  What of a network is not of `knowledge`: the rows of `networks` that travel, with the e-mail of each member.
  The composition root implements it: `knowledge` calls no other context.
  """

  @doc """
  The lines of every travelling table of `networks`, from one snapshot, by collection and in order.
  """
  @callback read(network_id :: String.t()) ::
              {:ok, [{collection :: String.t(), [map()]}]} | {:error, term()}

  @doc "The version of Tejente that writes the package."
  @callback version() :: String.t()
end
