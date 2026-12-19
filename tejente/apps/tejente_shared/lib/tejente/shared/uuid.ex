defmodule Tejente.Shared.Uuid do
  @moduledoc "Validates (never generates) UUID strings. Generation belongs to the caller."

  @regex ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  @spec validate(term()) :: {:ok, String.t()} | {:error, :type | :format}
  def validate(raw) when is_binary(raw) do
    downcased = String.downcase(raw)
    if Regex.match?(@regex, downcased), do: {:ok, downcased}, else: {:error, :format}
  end

  def validate(_raw), do: {:error, :type}

  @doc "Defines a UUID value object in the using module."
  defmacro __using__(_opts) do
    quote do
      use Tejente.Shared.ValueObject

      @impl true
      def new(raw),
        do: Tejente.Shared.ValueObject.build(__MODULE__, Tejente.Shared.Uuid.validate(raw))
    end
  end
end
