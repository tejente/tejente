defmodule Tejente.Networks.Settings.Application.LoadNetworkAiKey do
  @moduledoc """
  AIK3: the key the AI of a network is paid with. Only for the system actor. `input`: `actor`, `network`.

  `{:ok, :none}` when the network has none of its own; `{:ok, :required}` when it has none and the instance demands
  one, so it is not to use the one of the instance (AIK6); `{:ok, {:ready, %{secret, revision, failing?}}}`, with the
  key wrapped in a function so that nothing prints it; or `{:ok, {:unreadable, revision}}`, which is never to be
  taken as having none (AIK4).
  """

  alias Tejente.Networks.Networks.Domain.NetworkId

  @spec run(map(), map()) :: {:ok, term()} | {:error, {:forbidden, :system}}
  def run(input, deps \\ deps())

  def run(%{actor: %{kind: :system}, network: network}, deps) do
    case deps.ai_keys.get(network) do
      nil -> {:ok, if(required?(network, deps), do: :required, else: :none)}
      key -> {:ok, open(key, deps)}
    end
  end

  def run(_input, _deps), do: {:error, {:forbidden, :system}}

  defp required?(network, deps) do
    case NetworkId.new(network) do
      {:ok, id} -> match?(%{own_ai_key_required: true}, deps.repository.search(id))
      _ -> false
    end
  end

  defp open(key, deps) do
    case deps.ai_key_cipher.decrypt(key.network_id, key.secret) do
      {:ok, plain} ->
        {:ready,
         %{
           secret: fn -> plain end,
           revision: key.updated_at,
           failing?: not is_nil(key.failure)
         }}

      :error ->
        {:unreadable, key.updated_at}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
