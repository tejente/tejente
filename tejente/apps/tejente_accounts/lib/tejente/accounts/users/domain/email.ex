defmodule Tejente.Accounts.Users.Domain.Email do
  @moduledoc "Login identifier: trimmed, downcased, `local@domain.tld`, at most 160 characters."
  use Tejente.Shared.ValueObject
  alias Tejente.Shared.ValueObject

  @format ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  @impl true
  def new(raw) do
    result =
      with {:ok, text} <- ValueObject.text(raw, 3..160) do
        email = String.downcase(text)
        if email =~ @format, do: {:ok, email}, else: {:error, :format}
      end

    ValueObject.build(__MODULE__, result)
  end
end
