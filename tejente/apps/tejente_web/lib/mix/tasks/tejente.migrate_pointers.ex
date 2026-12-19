defmodule Mix.Tasks.Tejente.MigratePointers do
  @shortdoc "Moves the old pointer claims of a network to the pointers of ADR-061"
  @moduledoc """
  PT28:

      mix tejente.migrate_pointers --network NETWORK_ID [--dry-run] [--actor MEMBER_ID]

  One step per run for every active claim of type `pointer` (see
  `Tejente.Knowledge.Claims.Application.MigrateLegacyPointers`): first it proposes the pointer; once the owner of the
  area approved it with `decide`, the next run proposes the `fact` claim linked to it and archives the old one.
  Repeating it makes nothing twice. `--dry-run` writes nothing. In a release (no Mix) use
  `TejenteWeb.Release.migrate_pointers/2`.
  """
  use Mix.Task
  use Boundary, top_level?: true, deps: [TejenteWeb]

  @switches [network: :string, dry_run: :boolean, actor: :string]

  @impl true
  def run(args) do
    {opts, rest, invalid} = OptionParser.parse(args, strict: @switches)

    if rest != [] or invalid != [] or !opts[:network] do
      Mix.raise(
        "usage: mix tejente.migrate_pointers --network NETWORK_ID [--dry-run] [--actor MEMBER_ID]"
      )
    end

    Mix.Task.run("app.start")

    case TejenteWeb.Release.migrate_pointers(
           opts[:network],
           Keyword.delete(opts, :network)
         ) do
      :ok -> :ok
      {:error, message} -> Mix.raise(message)
    end
  end
end
