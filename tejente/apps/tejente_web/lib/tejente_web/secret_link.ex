defmodule TejenteWeb.SecretLink do
  @moduledoc "What the public pages of a one-time secret take from the network named in their link."
  alias TejenteWeb.Composition

  @doc "The deps of the network of a link, or `:error`."
  @spec context(term()) ::
          {:ok, Tejente.Knowledge.Shared.Application.Deps.t(), String.t()} | :error
  def context(network) when is_binary(network) and byte_size(network) <= 63 do
    case Composition.load_config(network) do
      {:ok, config, _status} -> {:ok, Composition.deps(network, config), network}
      _ -> :error
    end
  end

  def context(_network), do: :error
end
