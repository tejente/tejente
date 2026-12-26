defmodule Tejente.Knowledge.Shared.Application.VaultRead do
  @moduledoc """
  CU36: the line the server log gets when a stored content cannot be read, for whoever runs the server. Every
  place that answers for such a content calls it, once. It has the reference, the network and the reason
  (`cannot_open` or `unavailable`), never the content, a key, a file name or the person.
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, VaultReadError}

  require Logger

  @doc "For a vault that raised. A vault that already wrote its own line says so (`logged`)."
  @spec failed(Scope.t(), VaultReadError.t()) :: :ok
  def failed(_scope, %VaultReadError{logged: true}), do: :ok
  def failed(scope, %VaultReadError{label: label, reason: reason}), do: warn(scope, label, reason)

  @doc """
  For a `get` or `open` that answered nil for a content something points at. It is nil too for a content that
  is kept and not given whole (too big, or a storage that does not answer and says so itself): no line then.
  """
  @spec missing(module(), Scope.t(), String.t()) :: :ok
  def missing(vault, scope, ref),
    do: if(vault.exists?(scope, ref), do: :ok, else: warn(scope, ref, :cannot_open))

  defp warn(scope, label, reason),
    do:
      Logger.warning(
        "vault file #{label} of network #{scope.network_id} cannot be read: #{reason}"
      )
end
