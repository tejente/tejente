defmodule Tejente.Accounts.Users.Domain.Role do
  @moduledoc "Name of a role (`admin`, `instructor`…). Which roles exist is configuration."
  use Tejente.Shared.ValueObject

  @impl true
  def new(raw) when is_binary(raw) do
    result = if raw =~ ~r/^[a-z][a-z0-9_]{0,39}$/, do: {:ok, raw}, else: {:error, :format}
    Tejente.Shared.ValueObject.build(__MODULE__, result)
  end

  def new(_raw), do: {:error, {:invalid, __MODULE__, :type}}
end
