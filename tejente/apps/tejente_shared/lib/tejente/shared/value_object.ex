defmodule Tejente.Shared.ValueObject do
  @moduledoc """
  Base for single-value value objects.

  `use Tejente.Shared.ValueObject` defines the struct, `value/1` and `new!/1`; the using
  module implements `new/1`, which returns `{:ok, vo}` or `{:error, error()}`.
  """

  @type error :: {:invalid, module(), atom()}
  @callback new(term()) :: {:ok, struct()} | {:error, error()}

  defmacro __using__(_opts) do
    quote do
      @behaviour Tejente.Shared.ValueObject
      @enforce_keys [:value]
      defstruct [:value]

      @type t :: %__MODULE__{value: term()}

      @spec value(t()) :: term()
      def value(%__MODULE__{value: value}), do: value

      @doc "Builds the value object or raises. Only for tests and trusted data."
      @spec new!(term()) :: t()
      def new!(raw) do
        case new(raw) do
          {:ok, value_object} -> value_object
          {:error, reason} -> raise ArgumentError, inspect(reason)
        end
      end
    end
  end

  @doc "Validates a trimmed UTF-8 string whose length (in graphemes) is within `range`."
  @spec text(term(), Range.t()) :: {:ok, String.t()} | {:error, :type | :encoding | :length}
  def text(raw, range) when is_binary(raw) do
    if String.valid?(raw) do
      trimmed = String.trim(raw)
      if String.length(trimmed) in range, do: {:ok, trimmed}, else: {:error, :length}
    else
      {:error, :encoding}
    end
  end

  def text(_raw, _range), do: {:error, :type}

  @doc "Wraps a validation result into the value object `module` or a typed error."
  @spec build(module(), {:ok, term()} | {:error, atom()}) ::
          {:ok, struct()} | {:error, error()}
  def build(module, {:ok, value}), do: {:ok, struct!(module, value: value)}
  def build(module, {:error, reason}), do: {:error, {:invalid, module, reason}}
end
