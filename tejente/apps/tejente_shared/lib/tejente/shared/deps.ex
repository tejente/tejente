defmodule Tejente.Shared.Deps do
  @moduledoc """
  Resolves the adapters of a use case at runtime from application config, so
  application code never depends on infrastructure at compile time:

      config :tejente_<ctx>, <Ctx>.<Module>, repository: ..., event_bus: ..., transaction: ...
  """
  @spec fetch(atom(), module()) :: map()
  def fetch(otp_app, key), do: otp_app |> Application.fetch_env!(key) |> Map.new()
end
