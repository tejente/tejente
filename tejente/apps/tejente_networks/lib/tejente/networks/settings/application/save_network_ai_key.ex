defmodule Tejente.Networks.Settings.Application.SaveNetworkAiKey do
  @moduledoc """
  AIK1, AIK2: an administrator of a network saves the OpenRouter key its AI is paid with, only when a test with
  that key succeeds. A suspended network takes no writes (TN5).

  `input`: `actor`, `network`, `secret` and `test`: a function of the key, wrapped in a function so that nothing
  prints it, that answers `:ok` or `{:error, reason}`. It is called outside any transaction.

  `{:error, {:invalid, module, :secret}}` refuses what was written; `{:error, {:test_failed, reason}}` is the
  answer of the test. In both nothing changes.
  """
  alias Tejente.Networks.Networks.Domain.NetworkId
  alias Tejente.Networks.Settings.Application.NetworkAiKeyAccess
  alias Tejente.Networks.Settings.Domain.AiKey

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- NetworkAiKeyAccess.admin(input, deps),
         :ok <- NetworkAiKeyAccess.writable(network),
         {:ok, plain} <- parse(input[:secret]),
         :ok <- tested(input.test, plain) do
      save(input, network.id.value, plain, deps)
    end
  end

  defp parse(secret) do
    with :error <- AiKey.parse(secret), do: {:error, {:invalid, __MODULE__, :secret}}
  end

  defp tested(test, plain) do
    case test.(fn -> plain end) do
      :ok -> :ok
      {:error, reason} -> {:error, {:test_failed, reason}}
    end
  end

  # the test took its time: the network and who asks are read again, with the row of the network locked until
  # the commit, so that one deleted or suspended meanwhile keeps nothing
  defp save(input, id, plain, deps) do
    deps.transaction.run(fn ->
      with %{} <- deps.repository.lock(NetworkId.new!(id)),
           {:ok, network, caller} <- NetworkAiKeyAccess.admin(input, deps),
           :ok <- NetworkAiKeyAccess.writable(network) do
        encrypted = deps.ai_key_cipher.encrypt(id, plain)
        :ok = deps.ai_keys.save(AiKey.new(id, plain, encrypted, deps.clock.utc_now()))
        :ok = NetworkAiKeyAccess.log(deps, id, caller, "saved")
        {:ok, :saved}
      end
    end)
    |> case do
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
