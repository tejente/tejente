defmodule Tejente.Accounts.ApiKeys.Domain.ApiKeyName do
  @moduledoc "Label chosen by the owner (e.g. CI, MCP agent): 1 to 80 characters."
  use Tejente.Shared.ValueObject
  alias Tejente.Shared.ValueObject

  @impl true
  def new(raw),
    do: ValueObject.build(__MODULE__, ValueObject.text(raw, 1..80))
end
