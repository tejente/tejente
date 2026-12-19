defmodule Tejente.Networks.Networks.Domain.NetworkId do
  @moduledoc """
  A network id: a lowercase slug (`acme`, `globex-2`), 1..63 characters. It
  appears in URLs (`/n/:network/mcp`), PubSub topics and lock keys (ADR-031).
  """
  use Tejente.Shared.ValueObject
  alias Tejente.Shared.ValueObject

  @slug ~r/^[a-z0-9][a-z0-9-]{0,62}$/

  @impl true
  def new(raw),
    do:
      ValueObject.build(
        __MODULE__,
        raw |> ValueObject.text(1..63) |> slug()
      )

  defp slug({:ok, text}),
    do: if(Regex.match?(@slug, text), do: {:ok, text}, else: {:error, :format})

  defp slug(error), do: error
end
