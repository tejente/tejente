defmodule Tejente.Knowledge.Documents.Application.CompleteUpload do
  @moduledoc """
  CU19 (ADR-092): the parts a file was sent in become one document. `cmd`: what `Deposit` takes (`area`,
  `title`, `tags`, `document_id`, `share_with`, `share_until`, `retain_until`) with `request_id`, `upload` (where
  the vault keeps the parts), `name`, `media_type`, `size`, `sha256` and `part_size`. `opts`: `key`, as in a
  deposit (CU14).

  Everything that can be refused without the bytes is refused first (`Deposit.prepare/3`); then the parts: each
  one must be there with the size the announced `size` and `part_size` give it. The parts are read in order into
  the vault, which hashes them as they go and stores nothing if they are not the `sha256` announced; the parts
  stay then, so one can be sent again. The request is idempotent as a deposit is: asking twice answers the same
  document. Once the file is kept the parts are removed.

  One completion of an upload runs at a time, on any server (CU31, ADR-105): it takes the claim of the
  upload first (`:completing` when another holds it), keeps it alive while it runs (`ClaimKeeper`) without a
  transaction open, and records the document only while it still holds it, in the same transaction. A
  completion that lost its claim records nothing and removes no part.

  Returns what `Deposit.run/4` returns.
  """
  alias Tejente.Knowledge.Documents.Application.{Access, ClaimKeeper, Deposit}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Storage, VaultRead, VaultStore}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, VaultReadError}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> complete(d, actor_id, cmd, Access.key(opts)) end)

  @doc "How many parts a file of `size` bytes has when each one is `part_size`."
  @spec parts(pos_integer(), pos_integer()) :: pos_integer()
  def parts(size, part_size), do: max(div(size + part_size - 1, part_size), 1)

  @doc "The size part `number` has."
  @spec part_size(pos_integer(), pos_integer(), pos_integer()) :: non_neg_integer()
  def part_size(size, part_size, number),
    do: min(part_size, size - (number - 1) * part_size)

  defp complete(d, actor_id, cmd, key) do
    idempotency = Context.idempotency_key("custody_deposit", cmd.request_id)

    case d.idempotency.get(d.scope, idempotency) do
      nil -> claimed(d, actor_id, cmd, key, idempotency)
      previous -> previous
    end
  end

  defp claimed(d, actor_id, cmd, key, idempotency) do
    claim = %{
      upload: cmd.upload,
      holder: Base.url_encode64(:crypto.strong_rand_bytes(18)),
      seconds: d.config.custody_claim_seconds
    }

    if not d.upload_claims.acquire(d.scope, claim.upload, claim.holder, claim.seconds),
      do: busy!()

    keeper = ClaimKeeper.start(d, claim)

    try do
      # who held the claim before may have finished since the first look
      case d.idempotency.get(d.scope, idempotency) do
        nil -> new_upload(d, actor_id, cmd, key, idempotency, claim)
        previous -> previous
      end
    after
      :ok = ClaimKeeper.stop(keeper)
      :ok = d.upload_claims.release(d.scope, claim.upload, claim.holder)
    end
  end

  defp busy!,
    do: Context.fail!(:completing, "This file is being completed: ask again in a moment")

  defp holds?(d, reader, claim),
    do: d.upload_claims.renew(reader, claim.upload, claim.holder, claim.seconds)

  defp new_upload(d, actor_id, cmd, key, idempotency, claim) do
    actor = Context.resolve!(d, actor_id)
    {:ok, %{area: area_id}} = d |> Deposit.prepare(actor_id, cmd) |> unwrap!()
    area = Context.must_area(d, area_id)

    count = parts(cmd.size, cmd.part_size)
    kept = d.vault.stage_parts(d.scope, cmd.upload)
    :ok = parts!(cmd, count, kept)

    guard = fn tx -> if holds?(d, tx, claim), do: :ok, else: busy!() end
    file = %{name: cmd.name, media_type: cmd.media_type, size: cmd.size, guard: guard}

    # sealed again from the parts, still there, if a retirement shredded it before the record
    result =
      VaultStore.keep(
        fn -> seal!(d, area, cmd, count) end,
        &Deposit.commit(d, actor, area, cmd, key, idempotency, &1, file)
      )

    # a retirement of the document removes these parts, should they stay
    :ok = d.vault.stage_bind(d.scope, cmd.upload, result.document_id)

    # parts another completion has claimed meanwhile are left to it, and to the sweep
    _ = holds?(d, d.scope, claim) && drop_parts(d, cmd.upload)
    result
  end

  defp drop_parts(d, upload) do
    :ok = d.vault.stage_drop(d.scope, upload)
    :ok = Storage.forget_upload(d, upload)
  end

  defp unwrap!({:ok, _} = ok), do: ok
  defp unwrap!({:error, %DomainError{} = error}), do: Context.fail!(error.code, error.message)

  defp parts!(cmd, count, kept) do
    missing = for n <- 1..count, not is_map_key(kept, n), do: n

    if missing != [],
      do:
        Context.fail!(
          :parts_missing,
          "Parts #{Enum.join(missing, ", ")} of #{count} have not been sent: PUT them and complete again"
        )

    wrong =
      for n <- 1..count, kept[n] != part_size(cmd.size, cmd.part_size, n), do: n

    case wrong do
      [] ->
        :ok

      [n | _] ->
        Context.fail!(
          :part_size_mismatch,
          "Part #{n} has #{kept[n]} bytes and must have #{part_size(cmd.size, cmd.part_size, n)}: send it again"
        )
    end
  end

  defp seal!(d, area, cmd, count) do
    source = Stream.flat_map(1..count, &d.vault.stage_stream(d.scope, cmd.upload, &1))
    meta = Deposit.vault_meta(area, cmd.name, cmd.media_type)

    file = %{fingerprint: cmd.sha256, bytes: cmd.size, upload: cmd.upload}
    write = fn -> VaultStore.written(d, fn -> put(d, source, meta, cmd.sha256) end) end

    case Storage.storing(d, file, write) do
      {:ok, stored} ->
        stored

      {:error, :hash_mismatch} ->
        Context.fail!(
          :hash_mismatch,
          "The parts together do not have the sha256 announced: send again the ones that are wrong"
        )

      {:error, :no_space} ->
        Context.fail!(:insufficient_storage, "The server has no room to keep this file now")

      {:error, _} ->
        VaultStore.unavailable!()
    end
  end

  # A part that does not open (altered, moved) is the sender's to send again, one that the storage does not
  # give now only asks to complete again; neither is a crash.
  defp put(d, source, meta, fingerprint) do
    d.vault.put_stream(d.scope, source, meta, fingerprint)
  rescue
    error in VaultReadError ->
      VaultRead.failed(d.scope, error)

      case error.reason do
        :cannot_open ->
          Context.fail!(:content_unavailable, "A part cannot be read back: send the parts again")

        :unavailable ->
          VaultStore.unavailable!()
      end
  end
end
