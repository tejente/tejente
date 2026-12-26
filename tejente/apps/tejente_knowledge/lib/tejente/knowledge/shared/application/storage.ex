defmodule Tejente.Knowledge.Shared.Application.Storage do
  @moduledoc """
  OR10, OR11: a network with a limit of storage takes no file that passes it. Every way a file enters goes through
  `storing/3` (whole, or made of the parts of an upload) or `part/4`, which note its bytes before a single one is
  written and forget them when the write fails. A network with no limit is asked for it and nothing else.

  The refusal says the limit and not what is used: that would tell anybody who writes the size of the files they
  cannot see (ADR-071). The administrators read it in the settings (`usage/1`).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  # parts wait this long after their link ends, as the vault sweeps them
  @grace 600
  # a file pending for longer was left by a server that died
  @pending_seconds 3600

  @doc "`{used, limit}` in bytes, or nil when the network has no limit."
  @spec usage(Deps.t()) :: {non_neg_integer(), pos_integer()} | nil
  def usage(d) do
    with limit when is_integer(limit) <- d.storage.limit(d.scope),
         do: {d.storage.used(d.scope, %{}, part_seconds(d)), limit}
  end

  @doc """
  Refuses now a file that would not fit, before its bytes are asked for. `file`: `size` and, if known, `sha256` and
  `upload`, whose parts are the same bytes.
  """
  @spec fits!(Deps.t(), map()) :: :ok
  def fits!(d, file) do
    with limit when is_integer(limit) <- d.storage.limit(d.scope) do
      except = %{key: file[:sha256] && ref(file.sha256), upload: file[:upload]}

      if d.storage.used(d.scope, except, part_seconds(d)) + file.size > limit,
        do: full!(limit)
    end

    :ok
  end

  @doc """
  Runs `write`, which stores the file of `fingerprint` and `bytes` and answers `{:ok, _}` or `{:error, _}`, if it fits;
  `upload` is the one it is made of. Outside any transaction.
  """
  @spec storing(Deps.t(), map(), (-> result)) :: result
        when result: {:ok, term()} | {:error, term()}
  def storing(d, %{fingerprint: fingerprint, bytes: bytes} = file, write) do
    entry = %{key: ref(fingerprint), bytes: bytes, upload: file[:upload], part?: false}

    if reserve!(d, entry), do: written(d, entry, write), else: write.()
  end

  defp written(d, entry, write) do
    case write.() do
      {:ok, _} = stored ->
        # not when a retirement shredded it meanwhile: it is stored again (ADR-111)
        if d.vault.exists?(d.scope, entry.key), do: :ok = d.storage.keep(d.scope, entry)
        stored

      {:error, _} = error ->
        :ok = d.storage.release(d.scope, entry.key)
        error
    end
  catch
    kind, reason ->
      :ok = d.storage.release(d.scope, entry.key)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  @doc "Notes a part that is going to be written, if it fits."
  @spec part(Deps.t(), String.t(), pos_integer(), pos_integer()) ::
          :ok | {:error, DomainError.t()}
  def part(d, upload, number, bytes) do
    entry = %{key: part_key(upload, number), bytes: bytes, upload: upload, part?: true}

    case Context.run(fn -> reserve!(d, entry) end) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  @doc "The file is shredded: in the transaction of the retirement."
  def forget(d, tx, ref), do: d.storage.forget(tx, ref)

  @doc "The parts of an upload are removed."
  def forget_upload(d, upload), do: d.storage.forget_upload(d.scope, upload)

  # whether the network has a limit, and so an entry
  defp reserve!(d, entry) do
    case d.storage.limit(d.scope) do
      nil ->
        false

      limit ->
        :ok = settle(d)

        case d.storage.reserve(d.scope, entry, limit, part_seconds(d)) do
          :ok -> true
          :full -> full!(limit)
        end
    end
  end

  # what a server that died left pending: kept if the vault has it, which it asks to no external service
  defp settle(d) do
    for ref <- d.storage.pending(d.scope, @pending_seconds) do
      if d.vault.exists?(d.scope, ref),
        do: :ok = d.storage.keep(d.scope, %{key: ref, bytes: nil, upload: nil, part?: false}),
        else: :ok = d.storage.release(d.scope, ref)
    end

    :ok
  end

  defp full!(limit) do
    Context.fail!(
      :storage_full,
      "This network keeps at most #{megabytes(limit)} MB of files and this one does not fit: retire documents " <>
        "nobody needs. Its administrators see how much is used in Settings"
    )
  end

  defp megabytes(bytes), do: div(bytes, 1_000_000)

  # as every vault names a content
  defp ref("sha256:" <> hash), do: "vault_" <> hash
  defp ref(hash), do: "vault_" <> hash

  defp part_key(upload, number), do: "part:#{upload}:#{number}"
  defp part_seconds(d), do: d.config.custody_stage_seconds + @grace
end
