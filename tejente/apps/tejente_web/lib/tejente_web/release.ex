defmodule TejenteWeb.Release do
  @moduledoc """
  Operator commands for a running release (no Mix), run against the live node:

      bin/tejente rpc 'TejenteWeb.Release.make_instance_admin("you@example.com")'

  `make_instance_admin/1` gives an existing account (one that accepted an invitation, or the one
  created from `TEJENTE_ADMIN_EMAIL`) the role that creates and manages
  networks. The instance admin belongs to no network and reads no claims (ADR-032).

      bin/tejente rpc 'TejenteWeb.Release.migrate_pointers("muse", dry_run: true)'

  `migrate_pointers/2` moves the old pointer claims of a network to the pointers of ADR-061, one step per run
  (PT28). `mix tejente.migrate_pointers` is the same outside a release.

      TEJENTE_VAULT_BACKEND=s3 bin/tejente eval 'TejenteWeb.Release.copy_vault_to_s3()'
      bin/tejente eval 'TejenteWeb.Release.remove_local_vault(dry_run: true)'
      bin/tejente eval 'TejenteWeb.Release.remove_local_vault(confirm: true)'

  `copy_vault_to_s3/0` and `remove_local_vault/1` move a disk vault to S3 (AD10-AD13, `docs/FILE_UPLOADS.md`).
  They are run with `eval`, which starts no web server: they open the database themselves. A run that leaves
  something undone ends the command with status 1.

      bin/tejente rpc 'TejenteWeb.Release.fill_query_columns()'

  `fill_query_columns/0` fills, after the migrations of SPRINT-157, what the handoff list and the claim links of
  the works are read from, for the rows written before them (ADR-146). Nothing answers wrong without it; it
  works in batches and may be run again. Also with `eval`.
  """
  alias Tejente.Accounts.Users.Application.GrantRoleByEmail
  alias Tejente.EventBus.Release, as: Database
  alias Tejente.Knowledge.Claims.Application.MigrateLegacyPointers
  alias Tejente.Knowledge.Infrastructure.QueryColumnsFill
  alias Tejente.Knowledge.Infrastructure.VaultMigration
  alias Tejente.Knowledge.Shared.Infrastructure.Repo, as: KnowledgeRepo
  alias Tejente.Networks.Networks.Application.ListNetworks
  alias Tejente.Networks.Shared.Infrastructure.Repo, as: NetworksRepo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Composition

  @spec make_instance_admin(String.t()) :: :ok | {:error, String.t()}
  def make_instance_admin(email) when is_binary(email) do
    case GrantRoleByEmail.run(%{
           actor: Actor.system(),
           email: email,
           role: "instance_admin"
         }) do
      :ok ->
        :ok

      {:error, {:not_found, _, _}} ->
        {:error,
         "No account with that e-mail: accounts come from invitations or from TEJENTE_ADMIN_EMAIL."}

      {:error, {:account_in_network, _}} ->
        {:error,
         "That account is a member of a network, and an instance account is never one: use a " <>
           "different account, or remove this one from its networks first."}

      {:error, _other} ->
        {:error, "Could not grant the role."}
    end
  end

  @spec migrate_pointers(String.t(), keyword()) :: :ok | {:error, String.t()}
  def migrate_pointers(network_id, opts \\ []) when is_binary(network_id) do
    with {:ok, config, _status} <- Composition.load_config(network_id),
         deps = Composition.deps(network_id, config, caller: %{actor: "system"}),
         {:ok, report} <- MigrateLegacyPointers.run(deps, Map.new(opts)) do
      IO.puts(format_migration(report))
    else
      {:error, %{message: message}} -> {:error, message}
      {:error, reason} -> {:error, "Network #{network_id} cannot be served: #{inspect(reason)}"}
    end
  end

  @doc "Fills the query columns and links of the rows written before them (PF21)."
  @spec fill_query_columns() :: :ok
  def fill_query_columns do
    %{handoffs: handoffs, work_items: works, left: left} =
      with_networks(&QueryColumnsFill.run(Map.keys(&1)))

    IO.puts("Filled: #{handoffs} handoffs, #{works} works. Still unfilled: #{left}.")
  end

  @doc "Copies the files of the disk vault to S3 (AD10-AD12). It may be run again and again."
  @spec copy_vault_to_s3() :: :ok
  def copy_vault_to_s3 do
    case with_networks(&VaultMigration.copy/1) do
      {:ok, report} ->
        IO.puts(format_copy(report))
        if report.failed == [], do: :ok, else: fail()

      {:error, reason} ->
        refused(reason)
    end
  end

  @doc """
  Removes the local copy of the disk vault (AD13): `confirm: true` deletes, `dry_run: true` only lists.
  """
  @spec remove_local_vault(keyword()) :: :ok
  def remove_local_vault(opts \\ []) do
    case with_networks(&VaultMigration.remove_local(&1, opts)) do
      {:ok, report} ->
        IO.puts(format_removal(report, opts[:dry_run] == true))
        if report.failed == [], do: :ok, else: fail()

      {:error, {:blocked, report}} ->
        IO.puts(format_blocked(report))
        fail()

      {:error, reason} ->
        refused(reason)
    end
  end

  defp refused(reason) do
    IO.puts("Nothing was done: " <> refusal(reason))
    fail()
  end

  # the status of the command under `eval`, with no stack trace; under `rpc` the server goes on
  defp fail, do: exit({:shutdown, 1})

  defp refusal(:no_s3),
    do:
      "the vault is not on S3 for this command. Set TEJENTE_VAULT_BACKEND=s3 and the TEJENTE_S3_* " <>
        "variables."

  defp refusal(:unknown_folders),
    do:
      "none of the folders of the vault directory is of a network of this database. Check that " <>
        "DATABASE_URL and TEJENTE_VAULT_DIR are those of the same server."

  defp refusal(:busy), do: "another copy or removal is running on this database."
  defp refusal(:not_confirmed), do: "pass confirm: true to delete, or dry_run: true to list."
  defp refusal({:vault_dir, :not_set}), do: "set TEJENTE_VAULT_DIR to the directory of the vault."

  defp refusal({:vault_dir, reason}),
    do: "the directory of TEJENTE_VAULT_DIR cannot be read (#{reason})."

  # The two repos these commands read, opened when the application is not running (`eval`).
  defp with_networks(fun) do
    # what `eval` leaves stopped: without `:tzdata` no date can be added to
    for app <- [:logger, :tzdata, :inets, :ssl],
        do: {:ok, _} = Application.ensure_all_started(app)

    for app <- [:tejente_networks, :tejente_knowledge], do: Application.load(app)

    Database.with_repo(KnowledgeRepo, fn ->
      Database.with_repo(NetworksRepo, fn -> fun.(networks()) end)
    end)
  end

  defp networks do
    {:ok, networks} = ListNetworks.run(%{actor: Actor.system()})
    Map.new(networks, &{&1.id, &1.status})
  end

  @doc false
  def format_copy(report) do
    [
      "Copy of the disk vault to S3",
      "  copied: #{length(report.copied)}",
      "  recorded by an earlier run, not read again: #{length(report.already)} " <>
        "(the dry run of the removal reads them)",
      "  shredded, not copied: #{length(report.shredded)}",
      "  removed from S3 because the disk shredded it: #{length(report.removed)}",
      "  gone from the disk but not shredded, left in S3: #{length(report.missing)}",
      "  failed: #{length(report.failed)}",
      restored(report.restored),
      files("Removed from S3:", report.removed),
      files(
        "Gone from the disk and left in S3 (nothing says they were shredded):",
        report.missing
      ),
      problems("Failed:", report.failed),
      left(report.left),
      parts(report.unfinished_parts)
    ]
    |> lines()
  end

  defp format_removal(report, dry_run?) do
    [
      if(dry_run?,
        do: "Dry run: nothing was deleted. It would delete #{length(report.deleted)} file(s):",
        else: heading(report) <> "\n  deleted: #{length(report.deleted)}"
      ),
      if(dry_run?, do: Enum.map(report.deleted, &("  " <> &1)), else: []),
      restored(report.restored),
      problems("Failed:", report.failed),
      left(report.left),
      parts(report.unfinished_parts)
    ]
    |> lines()
  end

  defp heading(%{deleted: [], failed: []}),
    do: "Nothing to remove: the folders of the networks hold no file of the vault"

  defp heading(%{deleted: []}), do: "Nothing was removed"
  defp heading(%{failed: []}), do: "Local copy of the vault removed"
  defp heading(_report), do: "Local copy of the vault removed in part"

  defp restored([]), do: []

  defp restored(files),
    do: files("  put back after a removal that stopped half way: #{length(files)}", files)

  defp format_blocked(report) do
    [
      "Not removed: nothing was deleted, because #{length(report.blocked)} file(s) are not safe in S3.",
      problems("", report.blocked),
      restored(report.restored),
      "Run the copy again, and see docs/FILE_UPLOADS.md.",
      left(report.left)
    ]
    |> lines()
  end

  defp lines(parts), do: parts |> List.flatten() |> Enum.reject(&(&1 == "")) |> Enum.join("\n")

  defp files(_title, []), do: []
  defp files(title, files), do: [title | Enum.map(files, &"  #{&1.network} #{&1.ref}")]

  defp problems(_title, []), do: []

  defp problems(title, problems),
    do: [title | Enum.map(problems, &("  " <> named(&1) <> ": " <> &1.reason))]

  # a problem of a whole folder has no ref
  defp named(%{network: network, ref: nil}), do: network
  defp named(%{network: network, ref: ref}), do: network <> " " <> ref

  defp left([]), do: []

  defp left(folders) do
    [
      "Folders left as they are, neither copied nor removed:"
      | Enum.map(folders, fn
          %{network: network, reason: :deleted} -> "  #{network}: deleted network"
          %{network: network, reason: :unknown} -> "  #{network}: no network of this database"
        end)
    ]
  end

  defp parts(0), do: []

  defp parts(count),
    do:
      "Uploads not completed, with parts on disk: #{count}. They are not copied nor removed: send those " <>
        "files again."

  @doc false
  def format_migration(%{claims: []}), do: "No active claim of type pointer: nothing to migrate."

  def format_migration(%{dry_run: dry_run, claims: claims}) do
    head = if dry_run, do: "Dry run: nothing was written.\n", else: ""

    lines =
      Enum.map_join(claims, "\n", fn c ->
        ids =
          for key <- [:pointer_id, :fact_id], id = c[key], into: "", do: " #{key}=#{id}"

        detail = if c[:detail], do: " (#{c.detail})", else: ""

        "#{c.claim_id} [#{c.area}] #{c.status} actions=#{Enum.join(c.actions, ",")}#{ids}#{detail}"
      end)

    head <>
      lines <>
      "\nThe owner of each area approves what was proposed with decide; then run it again."
  end
end
