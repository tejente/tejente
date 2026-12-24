defmodule Tejente.Networks.Settings.Application.SaveNetworkMail do
  @moduledoc """
  ML5, ML6: an administrator of a network saves its mail, only when a test with exactly what would be stored
  succeeds. A suspended network takes no writes (TN5).

  `input`: `actor`, `network`, `provider`, `from`, `host`, `port`, `encryption`, `username`, `secret` (empty
  keeps the stored one while provider, server, port and user stay) and `test`: a function of what is needed to
  send that answers `:ok` or `{:error, reason}`. It is called outside any transaction.

  `{:error, {:invalid, module, field}}` refuses what was written; `{:error, {:test_failed, reason}}` is the
  answer of the test. In both nothing changes.
  """
  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}
  alias Tejente.Networks.Settings.Application.NetworkMailAccess
  alias Tejente.Networks.Settings.Domain.MailSettings

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- NetworkMailAccess.admin(input, deps),
         :ok <- writable(network),
         id = network.id.value,
         {:ok, settings, plain} <- candidate(input, id, deps),
         :ok <- tested(input.test, settings, plain) do
      save(input, settings, deps)
    end
  end

  defp writable(network) do
    if Network.writable?(network),
      do: :ok,
      else: {:error, {:network_suspended, network.id.value}}
  end

  # the settings to store, with their secret encrypted, and the secret to test them with
  defp candidate(input, id, deps) do
    current = deps.mail_settings.get(id)
    stored = NetworkMailAccess.secret(current, deps)

    case MailSettings.change(current, id, input, match?({:ok, _}, stored)) do
      {:ok, settings, :none} ->
        {:ok, settings, nil}

      {:ok, settings, :keep} ->
        {:ok, plain} = stored
        {:ok, %{settings | secret: current.secret}, plain}

      {:ok, settings, {:replace, plain}} ->
        {:ok, %{settings | secret: deps.mail_cipher.encrypt(id, plain)}, plain}

      {:error, field} ->
        {:error, {:invalid, __MODULE__, field}}
    end
  end

  defp tested(test, settings, plain) do
    case test.(NetworkMailAccess.delivery(settings, plain)) do
      :ok -> :ok
      {:error, reason} -> {:error, {:test_failed, reason}}
    end
  end

  # the test took its time: the network and who asks are read again, with the row of the network locked until
  # the commit, so that one deleted or suspended meanwhile keeps nothing
  defp save(input, settings, deps) do
    deps.transaction.run(fn ->
      with %{} <- deps.repository.lock(NetworkId.new!(settings.network_id)),
           {:ok, network, caller} <- NetworkMailAccess.admin(input, deps),
           :ok <- writable(network) do
        store(settings, caller, deps)
      end
    end)
    |> case do
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp store(settings, caller, deps) do
    settings = %{settings | updated_at: deps.clock.utc_now(), failed_at: nil, failure: nil}
    :ok = deps.mail_settings.save(settings)
    :ok = NetworkMailAccess.log(deps, settings.network_id, caller, "saved", settings.provider)
    {:ok, :saved}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
