defmodule TejenteWeb.NetworkAiKey do
  @moduledoc """
  The OpenRouter key of a network (AIK1–AIK6), at the web edge: `networks` keeps it and `knowledge` pays with it, and
  neither knows the other. `load/1` and `record/3` are what `config :tejente_knowledge, OpenRouter, network_key:,
  network_key_result:` names; they are called on every AI call, outside any transaction.
  """
  alias Tejente.Knowledge.Shared.Application.CheckNetworkAiKey

  alias Tejente.Networks.Settings.Application.{
    GetNetworkAiKey,
    LoadNetworkAiKey,
    RecordNetworkAiKeyResult
  }

  alias Tejente.Shared.Actor
  alias TejenteWeb.Composition

  @doc "Which key pays the AI of `network`."
  @spec load(String.t()) ::
          :none | :required | {:ready, map()} | {:unreadable, DateTime.t()}
  def load(network) do
    {:ok, answer} = LoadNetworkAiKey.run(%{actor: Actor.system(), network: network})
    answer
  end

  @doc "Keeps how a call paid with the key of `network` went."
  @spec record(String.t(), DateTime.t(), :ok | {:failed, atom()}) :: :ok
  def record(network, revision, result) do
    :ok =
      RecordNetworkAiKeyResult.run(%{
        actor: Actor.system(),
        network: network,
        revision: revision,
        result: result
      })
  end

  @doc "Tests a key before it is saved, with the models of the installation (AIK2)."
  @spec check(String.t(), String.t(), (-> String.t())) :: :ok | {:error, {atom(), atom()}}
  def check(network, actor_id, secret) do
    %{ai: ai, judge?: judge?} = Composition.probes()

    CheckNetworkAiKey.run(%{
      ai: ai,
      judge?: judge?,
      network: network,
      actor: actor_id,
      secret: secret
    })
  end

  @doc """
  What the administrators of a network are told on every screen, from the assigns of `NetScope`: `:missing` while
  the instance demands a key and there is none, `:failing` while the one there is does not work; `nil` otherwise and
  for the rest of the members.
  """
  @spec alert(map()) :: :missing | :failing | nil
  def alert(%{admin: true, current_actor: actor, network: network}) do
    case GetNetworkAiKey.run(%{actor: actor, network: network}) do
      {:ok, %{required?: true, key: nil}} -> :missing
      {:ok, %{key: %{failure: failure}}} when is_binary(failure) -> :failing
      _ -> nil
    end
  end

  def alert(_assigns), do: nil
end
