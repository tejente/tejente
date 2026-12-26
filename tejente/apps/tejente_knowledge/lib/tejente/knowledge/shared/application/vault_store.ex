defmodule Tejente.Knowledge.Shared.Application.VaultStore do
  @moduledoc false
  # Keeping a content and recording what points at it (CU33, CU34). The content is stored first, outside any
  # transaction, and until its record commits nothing holds it: a retirement of the same content may shred it.
  # So the record is written under `lock/0`, which a retirement takes to shred, and only if
  # the vault still has the content (`exists?/2` asks the database or the local disk, no external call). If it
  # does not, nothing is recorded and it is stored again. A success is never answered for a content that is
  # gone, and whatever fails leaves no record, so repeating the call is enough (ADR-111).
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Storage}
  alias Tejente.Knowledge.Shared.Domain.TargetKind

  # the store and one more, should a retirement shred between it and the record
  @attempts 2
  @lock "_vault"

  @doc "Held by whoever shreds (`CustodyEnd`) and by whoever records a content it has just stored."
  def lock, do: @lock

  @doc """
  Stores a content that is whole in memory; `vault_unavailable` when the vault cannot keep it and `storage_full` when
  it passes the limit of the network (OR10).
  """
  def put!(d, content, meta) do
    file = %{fingerprint: TargetKind.fingerprint(content), bytes: byte_size(content)}
    write = fn -> written(d, fn -> d.vault.put(d.scope, content, meta) end) end

    case Storage.storing(d, file, write) do
      {:ok, stored} -> stored
      {:error, _} -> unavailable!()
    end
  end

  @doc """
  Runs a write to the vault, outside any transaction, and then sees whether the network was deleted meanwhile
  (TN10): the purge may have passed before the content arrived. Fails with `not_found` when it was, with
  nothing of the network left in the vault, whatever the write answered or raised.
  """
  def written(d, write) do
    write.()
  after
    if purge_if_deleted(d),
      do: Context.fail!(:not_found, "Network #{d.scope.network_id} not found")
  end

  @doc """
  Removes the files of the network when it is deleted, and says whether it is. The delete records `:deleted`
  before it purges, so a write that does not see it here is one the purge has yet to remove. `:deleted` is
  final, so nothing of a network that lives is ever removed.
  """
  @spec purge_if_deleted(Deps.t()) :: boolean()
  def purge_if_deleted(d) do
    deleted? = d.network_status.status(d.scope) == :deleted
    if deleted?, do: :ok = d.vault.purge(d.scope)
    deleted?
  end

  @spec unavailable!() :: no_return()
  def unavailable!,
    do:
      Context.fail!(
        :vault_unavailable,
        "This server cannot keep files now: try again in a moment"
      )

  @doc """
  Runs `store.()`, outside any transaction, and `record.(stored)`, which opens its own and writes through
  `if_kept/3`. When the content was gone at the record, both run again.
  """
  def keep(store, record, attempts \\ @attempts) do
    case record.(store.()) do
      :content_gone when attempts > 1 -> keep(store, record, attempts - 1)
      :content_gone -> unavailable!()
      result -> result
    end
  end

  @doc """
  Inside the transaction of the record, which holds `lock/0`, before its first write:
  `write.()`, or `:content_gone` when `ref` is no longer kept. A `ref` of nil is a record with no content.
  """
  def if_kept(d, ref, write) do
    if is_nil(ref) or d.vault.exists?(d.scope, ref), do: write.(), else: :content_gone
  end
end
