defmodule Tejente.Knowledge.Documents.Application.GetStorage do
  @moduledoc """
  OR11: what the files of the network take and the most they may, `%{used, limit}` in bytes, or nil when it has no
  limit. For its administrators: the delivery edge checks it, as with every use case of the settings.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Storage}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t()) :: {:ok, map() | nil} | {:error, DomainError.t()}
  def run(%Deps{} = d) do
    Context.run(fn ->
      with {used, limit} <- Storage.usage(d), do: %{used: used, limit: limit}
    end)
  end
end
