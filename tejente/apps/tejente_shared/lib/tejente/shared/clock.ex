defmodule Tejente.Shared.Clock do
  @moduledoc "Time port, so that adapters stamping events can be tested deterministically."
  @callback utc_now() :: DateTime.t()

  @behaviour __MODULE__
  @impl true
  def utc_now, do: DateTime.utc_now()
end
