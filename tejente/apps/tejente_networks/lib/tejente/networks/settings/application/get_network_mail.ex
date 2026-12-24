defmodule Tejente.Networks.Settings.Application.GetNetworkMail do
  @moduledoc """
  ML5: what an administrator of a network sees of its mail: everything but the secret, and whether there is one.
  `input`: `actor`, `network`. `{:ok, nil}` when the network has none of its own. A secret that cannot be read
  is told as the failure `"unreadable"`.
  """
  alias Tejente.Networks.Settings.Application.NetworkMailAccess

  @spec run(map(), map()) :: {:ok, map() | nil} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- NetworkMailAccess.admin(input, deps) do
      {:ok, view(deps.mail_settings.get(network.id.value), deps)}
    end
  end

  defp view(nil, _deps), do: nil

  defp view(settings, deps) do
    unreadable? = NetworkMailAccess.secret(settings, deps) == :error

    settings
    |> Map.take([:provider, :from, :host, :port, :encryption, :username, :failed_at, :failure])
    |> Map.merge(%{secret?: is_binary(settings.secret), unreadable?: unreadable?})
    |> then(&if(unreadable?, do: %{&1 | failure: "unreadable"}, else: &1))
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
