defmodule TejenteWeb.Operator.IndexAliases do
  @moduledoc """
  Backfills the retrieval aliases of the active claims of a network (ADR-039): the phrasings
  an import generated, the ones the question cache holds or, failing both, three the model
  writes.

  It is the same use case the periodic sweep runs; this is for the first deploy and for a
  full backfill. Idempotent: a claim whose aliases already match its version is skipped.

    * `TEJENTE_ALIASES_NETWORK` (required)
    * `TEJENTE_ALIASES_LIMIT` (default all)

  From a release: `bin/tejente rpc "TejenteWeb.Operator.IndexAliases.run()"`.
  """
  alias Tejente.Knowledge.Search.Application.IndexAliases, as: IndexClaim
  alias TejenteWeb.Composition

  @spec run(map()) :: :ok
  def run(env \\ System.get_env()) do
    network = env["TEJENTE_ALIASES_NETWORK"] || raise "Set TEJENTE_ALIASES_NETWORK"
    limit = int(env["TEJENTE_ALIASES_LIMIT"], :infinity)

    d =
      case Composition.load_config(network) do
        {:ok, config, _status} -> Composition.deps(network, config, caller: %{actor: "operator"})
        {:error, reason} -> raise "Cannot load network #{network}: #{inspect(reason)}"
      end

    claims = d.claims.list(d.scope, %{states: [:active]}) |> take(limit)

    IO.puts("indexing aliases of #{length(claims)} claim(s) in #{network}…")

    {rows, skipped, failed} =
      Enum.reduce(claims, {0, 0, 0}, fn claim, {rows, skipped, failed} ->
        case IndexClaim.run(d, claim.id) do
          {:ok, %{indexed: 0, skipped: _}} ->
            {rows, skipped + 1, failed}

          {:ok, %{indexed: n}} ->
            {rows + n, skipped, failed}

          {:error, error} ->
            IO.puts(:stderr, "#{claim.id}: #{inspect(error)}")
            {rows, skipped, failed + 1}
        end
      end)

    IO.puts("#{rows} alias row(s) written · #{skipped} up to date · #{failed} failed")
  end

  defp take(list, :infinity), do: list
  defp take(list, n), do: Enum.take(list, n)

  defp int(nil, default), do: default

  defp int(value, default) do
    case Integer.parse(value) do
      {n, ""} -> n
      _ -> default
    end
  end
end
