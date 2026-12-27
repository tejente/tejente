defmodule Tejente.Networks.Settings.Application.LoadNetworkAiKey do
  @moduledoc """
  AIK3: the key the AI of a network is paid with. Only for the system actor. `input`: `actor`, `network`.

  The first of these that holds (AIK7): a key of its own, `{:ok, {:ready, %{secret, revision, failing?}}}`, with
  the key wrapped in a function so that nothing prints it, or `{:ok, {:unreadable, revision}}`, which is never to be
  taken as having none (AIK4); a credit, `{:ok, {:credit, %{credit_usd, granted_at, monthly_cap_usd}}}`, also when a
  key is demanded; `{:ok, :required}` when the instance demands one, or the network was born from open
  registration, so it is not to use the one of the instance (AIK6); otherwise `{:ok, :none}`.
  """

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  @spec run(map(), map()) :: {:ok, term()} | {:error, {:forbidden, :system}}
  def run(input, deps \\ deps())

  def run(%{actor: %{kind: :system}, network: network}, deps) do
    case deps.ai_keys.get(network) do
      nil -> {:ok, without_key(network, deps)}
      key -> {:ok, open(key, deps)}
    end
  end

  def run(_input, _deps), do: {:error, {:forbidden, :system}}

  defp without_key(network, deps) do
    case deps.ai_credits.get(network) do
      nil -> if required?(network, deps), do: :required, else: :none
      credit -> {:credit, credit(credit, deps)}
    end
  end

  defp credit(credit, deps) do
    %{
      credit_usd: credit.credit_usd,
      granted_at: credit.granted_at,
      monthly_cap_usd: deps.registration.get().ai_monthly_cap_usd
    }
  end

  defp required?(network, deps) do
    with {:ok, id} <- NetworkId.new(network),
         %Network{} = found <- deps.repository.search(id) do
      Network.own_ai_key_required?(found)
    else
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
