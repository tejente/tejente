defmodule Tejente.Networks.Networks.Domain.AiSpend do
  @moduledoc """
  Port: what the AI credits of the whole instance spent in the UTC month that starts on `month`, in USD (AIK8), or
  `:unavailable` when it cannot be read. `knowledge` counts it, so the adapter is in the composition root.
  """
  @callback month_spent(month :: Date.t()) :: {:ok, Decimal.t()} | :unavailable
end
