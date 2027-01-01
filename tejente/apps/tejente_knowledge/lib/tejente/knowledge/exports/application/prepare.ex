defmodule Tejente.Knowledge.Exports.Application.Prepare do
  @moduledoc """
  The background process that makes an export (ADR-157). Holding its lease, it writes the rows of `knowledge`
  from one snapshot, then those of `networks`, then each content the rows refer to, and keeps the package
  sealed in the vault. No content is read inside a transaction.

  The two contexts are two databases transactions: `networks` is read before and after the snapshot, and if
  its areas, roles or settings changed in between, the rows are read again (EX5).

  `opts`: `turn`, a function that runs what reads the database when its turn comes (TN14), and `limits` and
  `lease_every` for tests.
  """
  alias Tejente.Knowledge.Documents.Application.CustodyEnd
  alias Tejente.Knowledge.Exports.Application.{Drop, Lease, Sealed, Workspace}
  alias Tejente.Knowledge.Exports.Domain.{Export, VaultRefs}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, VaultRead, VaultStore}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, VaultReadError}
  alias Tejente.Shared.NetworkPackage.Writer

  require Logger

  @max_attempts 3
  @max_rereads 3
  # what of `networks` the rows of `knowledge` point at
  @structure ~w(networks.networks networks.settings networks.roles networks.role_area_levels
                networks.area_visibility)
  @too_large ~w(line_too_long entry_too_large package_too_large too_many_entries too_complex)a

  @spec run(Deps.t(), String.t(), keyword()) :: :ok | :busy
  def run(%Deps{} = d, id, opts \\ []) do
    holder = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)

    case d.exports.claim(d.scope, id, holder, Lease.seconds()) do
      :busy -> :busy
      {:ok, export} -> prepare(%{d: d, id: id, holder: holder, opts: opts}, export)
    end
  end

  defp prepare(job, %Export{attempts: attempts}) when attempts > @max_attempts,
    do: failed(job, "interrupted", "the server stopped #{@max_attempts} times while preparing it")

  defp prepare(%{d: d} = job, export) do
    # what a server that died left half way: nothing of it is used
    Enum.each(export.refs, &(:ok = d.vault.shred(d.scope, &1)))

    Workspace.with_dir(fn dir ->
      renew = &d.exports.renew(d.scope, job.id, job.holder, Lease.seconds(), &1)
      lease = Lease.start(renew, dir, Keyword.get(job.opts, :lease_every, 15_000))

      try do
        build(Map.merge(job, %{dir: dir, lease: lease, protection: export.protection}), 1)
      after
        Lease.stop(lease)
      end
    end)
    |> case do
      {:ok, replaced} -> drop_replaced(d, replaced)
      {:error, reason} -> failed(job, reason)
      :lost -> d.exports.release(d.scope, job.id, job.holder)
    end
  rescue
    error in File.Error ->
      failed(job, {:unwritable, error.reason})
  end

  defp build(%{d: d} = job, read) do
    Lease.progress(job.lease, "rows")
    path = Path.join(job.dir, "package.zip")
    refs = :ets.new(:export_refs, [:bag, :private])

    try do
      with {:ok, before} <- d.network_source.read(d.scope.network_id),
           {:ok, writer} <- Writer.create(path, writer_options(job, before)) do
        case fill(job, writer, before, refs) do
          {:ok, writer} ->
            seal_and_keep(job, writer, path)

          :network_changed when read < @max_rereads ->
            :ok = Writer.abort(writer)
            build(job, read + 1)

          :network_changed ->
            :ok = Writer.abort(writer)
            {:error, :network_changed}

          {:error, reason} ->
            :ok = Writer.abort(writer)
            {:error, reason}
        end
      end
    after
      :ets.delete(refs)
    end
  end

  defp writer_options(%{d: d, opts: opts}, before) do
    %{"networks.networks" => [%{"name" => name}]} = Map.new(before)

    [
      network: %{id: d.scope.network_id, name: name},
      tejente_version: d.network_source.version(),
      created_at: Context.now(d)
    ] ++ Keyword.take(opts, [:limits, :write])
  end

  defp fill(%{d: d} = job, writer, before, refs) do
    turn = Keyword.get(job.opts, :turn, & &1.())

    with {:ok, writer} <- turn.(fn -> snapshot(d, writer, refs) end),
         {:ok, networks} <- d.network_source.read(d.scope.network_id),
         :ok <- same_structure(before, networks),
         {:ok, writer} <- collections(writer, networks) do
      files(job, writer, refs)
    end
  end

  defp same_structure(before, now) do
    if Map.take(Map.new(before), @structure) == Map.take(Map.new(now), @structure),
      do: :ok,
      else: :network_changed
  end

  defp snapshot(d, writer, refs) do
    d.package_rows.reduce(d.scope, writer, fn collection, lines, writer ->
      Writer.collection(writer, collection, Stream.each(lines, &note(refs, collection, &1)))
    end)
  end

  # what each content is referred to by, and the documents that had it, to name them
  defp note(refs, collection, line) do
    source = {collection, line["id"] || line["stream"]}
    Enum.each(VaultRefs.of(collection, line), &:ets.insert(refs, {&1, source}))
  end

  defp collections(writer, collections) do
    Enum.reduce_while(collections, {:ok, writer}, fn {name, lines}, {:ok, writer} ->
      case Writer.collection(writer, name, lines) do
        {:ok, writer} -> {:cont, {:ok, writer}}
        error -> {:halt, error}
      end
    end)
  end

  # -- the contents --------------------------------------------------------------------

  defp files(%{d: d} = job, writer, refs) do
    all = refs |> :ets.tab2list() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Enum.sort()
    total = length(all)

    all
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, writer, []}, fn {{ref, sources}, done}, {:ok, writer, metas} ->
      Lease.progress(job.lease, "files", done, total)

      case content(d, writer, ref) do
        {:ok, writer, meta} ->
          {:cont, {:ok, writer, [meta | metas]}}

        {:absent, reason, documents} ->
          {:cont, {:ok, Writer.missing(writer, sha(ref), reason, documents), metas}}

        :unreadable ->
          {:halt, {:error, {:file_unreadable, named(d, ref, sources)}}}

        {:error, refusal} ->
          {:halt, {:error, refusal}}
      end
    end)
    |> case do
      # the name and the media type of a file kept with no document are nowhere else
      {:ok, writer, metas} ->
        Writer.collection(writer, "knowledge.files", Enum.reverse(metas))

      error ->
        error
    end
  end

  defp sha("vault_" <> sha), do: sha

  defp content(d, writer, ref) do
    case d.vault.open(d.scope, ref) do
      nil -> absent(d, ref)
      stored -> copy(d, writer, ref, stored)
    end
  rescue
    error in VaultReadError ->
      # one shredded while it was being read is absent, not broken
      if d.vault.exists?(d.scope, ref) do
        VaultRead.failed(d.scope, error)
        :unreadable
      else
        absent(d, ref)
      end
  end

  defp copy(d, writer, ref, %{stream: stream, meta: meta}) do
    case Writer.file(writer, sha(ref), stream) do
      {:ok, writer} ->
        {:ok, writer, described(ref, meta)}

      {:error, {:hash_mismatch, _}} ->
        VaultRead.failed(d.scope, %VaultReadError{label: ref, reason: :cannot_open})
        :unreadable

      error ->
        error
    end
  end

  defp described(ref, meta) do
    %{
      "sha256" => sha(ref),
      "name" => meta[:name],
      "media_type" => meta[:media_type],
      "area" => meta[:area],
      "visibility" => meta[:visibility],
      "retain_until" => meta[:retain_until] && DateTime.to_iso8601(meta[:retain_until])
    }
  end

  # Gone for a reason: only a retired document had it, or nothing holds it any more (an older state of a claim,
  # an import that ended). Anything something still holds has to be there.
  defp absent(d, ref) do
    ids = d |> documents(ref) |> Enum.map(& &1.id) |> Enum.sort()

    case CustodyEnd.custody_of(d, d.scope, ref) do
      :retired -> {:absent, "retired", ids}
      :unknown -> {:absent, "not_kept", ids}
      :held -> unreadable(d, ref)
    end
  end

  defp unreadable(d, ref) do
    VaultRead.missing(d.vault, d.scope, ref)
    :unreadable
  end

  defp documents(d, ref), do: d.documents.list(d.scope, %{vault_ref: ref})

  # ids only: whoever reads it may not see the document itself
  defp named(d, ref, sources) do
    case documents(d, ref) do
      [] ->
        sources
        |> Enum.uniq()
        |> Enum.take(5)
        |> Enum.map_join(", ", fn {c, id} -> "#{c} #{id}" end)

      documents ->
        documents |> Enum.map(& &1.id) |> Enum.sort() |> Enum.join(", ")
    end
  end

  # -- keeping it ----------------------------------------------------------------------

  defp seal_and_keep(%{d: d} = job, writer, path) do
    Lease.progress(job.lease, "storing")

    with {:ok, _manifest} <- close(writer),
         {:ok, path} <- protected(job, path) do
      %{size: size} = File.stat!(path)
      {salt, hex} = Sealed.seal(path)
      ref = "vault_" <> hex

      if d.exports.add_ref(d.scope, job.id, job.holder, ref),
        do: store(job, ref, hex, Sealed.content(salt, path), size),
        else: :lost
    end
  end

  # NX20: with a password, what is kept and downloaded is the protected file and not the zip. Without its key
  # nothing is kept: an export asked with a password is never left open.
  defp protected(%{protection: nil}, path), do: {:ok, path}

  defp protected(%{d: d} = job, path) do
    target = path <> ".tejente"
    context = Export.seal_context(d.scope.network_id, job.id)

    case d.package_seal.protect(job.protection, context, path, target) do
      :ok ->
        File.rm!(path)
        {:ok, target}

      {:error, :no_key} ->
        {:error, :protection_lost}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp close(writer) do
    case Writer.close(writer) do
      {:ok, manifest} ->
        {:ok, manifest}

      error ->
        :ok = Writer.abort(writer)
        error
    end
  end

  defp store(%{d: d} = job, ref, hex, content, size) do
    meta = %{
      name: "network-export.zip",
      media_type: "application/zip",
      area: "_export",
      visibility: "_admin",
      retain_until: nil
    }

    # a network deleted meanwhile keeps nothing of it (TN12)
    stored =
      Context.run(fn ->
        VaultStore.written(d, fn ->
          d.vault.put_stream(d.scope, content, meta, "sha256:" <> hex)
        end)
      end)

    case stored do
      {:ok, {:ok, _}} -> finish(job, ref, size)
      {:ok, {:error, reason}} -> {:error, {:vault, reason}}
      {:error, %DomainError{code: :not_found}} -> :lost
    end
  end

  defp finish(%{d: d} = job, ref, size) do
    now = Context.now(d)
    expires_at = DateTime.add(now, Export.retention_seconds())
    done = %{ref: ref, size: size, ready_at: now, expires_at: expires_at}

    case d.exports.finish(d.scope, job.id, job.holder, done) do
      {:ok, replaced} ->
        {:ok, replaced}

      :lost ->
        :ok = d.vault.shred(d.scope, ref)
        :lost
    end
  end

  defp drop_replaced(d, ids) do
    for id <- ids, export = d.exports.get(d.scope, id), do: Drop.run(d, export)
    :ok
  end

  # -- failing ---------------------------------------------------------------------------

  defp failed(job, reason) do
    {failure, detail} = failure(reason)
    failed(job, failure, detail)
  end

  defp failed(%{d: d} = job, failure, detail) do
    Logger.warning(
      "export #{job.id} of network #{d.scope.network_id} failed: #{failure} #{detail}"
    )

    expires_at = DateTime.add(Context.now(d), Export.retention_seconds())

    # Only whoever still holds it drops its contents. A server that lost the lease touches nothing the row
    # names: another one may be preparing it, or have made it ready. What it stored itself it shreds where it
    # learns it lost it (`finish/3`).
    if d.exports.fail(d.scope, job.id, job.holder, failure, detail, expires_at),
      do: shred_all(d, job.id),
      else: :ok
  end

  defp shred_all(d, id) do
    with %Export{} = export <- d.exports.get(d.scope, id),
         do: Enum.each(export.refs, &(:ok = d.vault.shred(d.scope, &1)))

    :ok
  end

  defp failure({:unwritable, reason}) when reason in [:enospc, :edquot],
    do: {"no_space", "the server has no room to prepare it"}

  defp failure({:vault, reason}) when reason in [:no_space, :enospc, :edquot],
    do: {"no_space", "the server has no room to keep it"}

  defp failure({:vault, reason}), do: {"vault_unavailable", inspect(reason)}
  defp failure({:unwritable, reason}), do: {"unwritable", inspect(reason)}
  defp failure({:bad_row, table, row}), do: {"bad_row", "#{table} #{row}"}
  defp failure({:file_unreadable, named}), do: {"file_unreadable", named}

  defp failure({reason, name}) when reason in @too_large,
    do: {"too_large", "#{reason} #{name}"}

  defp failure(reason) when reason in [:too_slow, :network_changed, :protection_lost],
    do: {"#{reason}", nil}

  defp failure(reason), do: {"failed", inspect(reason)}
end
