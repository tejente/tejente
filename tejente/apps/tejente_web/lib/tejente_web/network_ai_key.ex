defmodule TejenteWeb.NetworkAiKey do
  @moduledoc """
  The OpenRouter key of a network (AIK1–AIK6), at the web edge: `networks` keeps it and `knowledge` pays with it, and
  neither knows the other. `load/1` and `record/3` are what `config :tejente_knowledge, OpenRouter, network_key:,
  network_key_result:` names; they are called on every AI call, outside any transaction.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Knowledge.Shared.Application.CheckNetworkAiKey

  alias Tejente.Networks.Settings.Application.{
    GetNetworkAiKey,
    LoadNetworkAiKey,
    RecordNetworkAiKeyResult
  }

  alias Tejente.Shared.Actor
  alias TejenteWeb.{AiCredit, Composition}

  @doc "Which key pays the AI of `network`."
  @spec load(String.t()) ::
          :none | :required | {:credit, map()} | {:ready, map()} | {:unreadable, DateTime.t()}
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
  What the administrators of a network are told on every screen, from the assigns of `NetScope`, one at a time:
  `:failing` while its own key does not work; with no key of its own, `:missing` where one is demanded and no credit
  pays, and for a credit `:spent` or `:capped` (OR20). `nil` otherwise and for the rest of the members. Only a
  network with a credit and no key reads what was spent.
  """
  @spec alert(map()) :: :missing | :failing | :spent | :capped | nil
  def alert(%{admin: true, current_actor: actor, network: network}) do
    case GetNetworkAiKey.run(%{actor: actor, network: network}) do
      {:ok, %{key: %{failure: failure}}} when is_binary(failure) -> :failing
      {:ok, %{key: nil, credit: %{} = terms}} -> credit_alert(network, terms)
      {:ok, %{key: nil, required?: true}} -> :missing
      _ -> nil
    end
  end

  def alert(_assigns), do: nil

  defp credit_alert(network, terms) do
    case AiCredit.of(network, terms, false).state do
      state when state in [:spent, :capped] -> state
      _ -> nil
    end
  end

  @doc "Why a key does not serve, as a sentence with no text of OpenRouter: the step of the test and its reason."
  @spec reason(atom(), atom()) :: String.t()
  def reason(_step, :rejected_key),
    do: gettext("OpenRouter rejects the key. Check that it is whole and has not been deleted.")

  def reason(_step, :management_key),
    do:
      gettext(
        "It is a management key, which cannot use models. Create a normal API key in OpenRouter."
      )

  def reason(_step, :no_credit),
    do: gettext("The account or the key has no credit left in OpenRouter.")

  def reason(_step, :refused),
    do:
      gettext(
        "OpenRouter refuses to use the key: it may have reached its spending limit or lack permission."
      )

  def reason(step, :unknown_model),
    do:
      gettext(
        "The key cannot use the %{model} of this installation. Check the privacy settings and the allowed models of your OpenRouter account.",
        model: model(step)
      )

  def reason(_step, :rate_limited),
    do: gettext("OpenRouter is limiting the requests now. Try again later.")

  def reason(_step, reason) when reason in [:timeout, :unreachable, :provider_error],
    do: gettext("OpenRouter does not answer now. Try again later.")

  def reason(_step, :disabled),
    do: gettext("This installation does not use OpenRouter, so a key has no use here.")

  def reason(_step, _other), do: gettext("It failed for another reason.")

  defp model(:embedding), do: gettext("search model")
  defp model(:llm), do: gettext("language model")
  defp model(:judge), do: gettext("answer checking model")
  defp model(_), do: gettext("model")
end
