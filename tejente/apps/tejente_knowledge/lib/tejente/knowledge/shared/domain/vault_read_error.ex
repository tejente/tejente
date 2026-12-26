defmodule Tejente.Knowledge.Shared.Domain.VaultReadError do
  @moduledoc """
  What a vault raises when it cannot give the bytes of a file or of a part (`label`), so a caller tells that
  apart from any other error. `reason`: `:cannot_open` (gone, altered, another key) or `:unavailable` (the
  storage does not give it now). `logged`: the vault that raised it already wrote its line (`VaultRead`).
  """
  defexception [:label, :reason, logged: false]

  @type t :: %__MODULE__{
          label: String.t(),
          reason: :cannot_open | :unavailable,
          logged: boolean()
        }

  @impl true
  def message(%{label: label, reason: :cannot_open}), do: "vault file #{label} cannot be opened"
  def message(%{label: label, reason: :unavailable}), do: "vault file #{label} is unavailable"
end
