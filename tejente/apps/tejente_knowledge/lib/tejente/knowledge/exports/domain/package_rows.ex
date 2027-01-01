defmodule Tejente.Knowledge.Exports.Domain.PackageRows do
  @moduledoc """
  The rows of `knowledge` that travel, as the lines of a package (`PackageTables`), all from one snapshot of
  the database (EX5): what is written while they are read is in none of them.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type reason :: {:bad_row, table :: String.t(), row :: String.t()} | :too_slow | term()

  @doc """
  Calls `fun` once for each travelling table with its collection and its lines, which are read as they are
  taken and only there. `{:error, reason}` of `fun` ends it. A row that cannot be made into a line ends it
  with `{:bad_row, table, row}`, and a read longer than its limit with `:too_slow`.
  """
  @callback reduce(Scope.t(), acc, (String.t(), Enumerable.t(), acc ->
                                      {:ok, acc} | {:error, term()})) ::
              {:ok, acc} | {:error, reason()}
            when acc: term()

  @doc "The names of the collections of `knowledge`, as the reader of a package takes them."
  @callback collections() :: [String.t()]
end
