defmodule Tejente.Knowledge.Shared.Domain.DomainError do
  @moduledoc """
  An expected business failure. Errors are data: domain
  functions return `{:error, %DomainError{}}`; the application layer may raise
  it to unwind a transaction and returns it as `{:error, error}` to callers.
  """
  defexception [:code, :message, details: %{}]

  @type t :: %__MODULE__{code: atom(), message: String.t(), details: map()}

  @spec new(atom(), String.t(), map()) :: t()
  def new(code, message, details \\ %{}) when is_atom(code),
    do: %__MODULE__{code: code, message: message, details: details}
end
