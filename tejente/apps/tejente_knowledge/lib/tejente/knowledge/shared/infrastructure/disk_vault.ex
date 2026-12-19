defmodule Tejente.Knowledge.Shared.Infrastructure.DiskVault do
  @moduledoc """
  Encrypted files on disk (AD1, ADR-026, ADR-031). Each file has its own key, wrapped with the key
  of its network, so `shred` can destroy one file's key. Content-addressed: the same bytes are
  stored once, and retention is never shortened. A network's files live in their own folder and
  are sealed with a key derived from the master key and the network id, so one network cannot
  read another's even by copying files. AES-256-GCM bound to the ref: a file swapped for another
  does not open. Losing the master key loses every file.

  `config :tejente_knowledge, #{inspect(__MODULE__)}, dir: path, key: <<32 bytes>>`.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault

  @ref ~r/^vault_[0-9a-f]{64}$/

  @impl true
  def put(scope, content, meta) do
    dir = network_dir(scope)
    File.mkdir_p!(dir)
    File.chmod!(dir, 0o700)

    hash = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
    ref = "vault_" <> hash
    fingerprint = "sha256:" <> hash
    previous = read_meta(dir, ref)
    file_key = if previous, do: unwrap(scope, previous, ref), else: :crypto.strong_rand_bytes(32)

    unless previous, do: write(dir, ref <> ".bin", seal(content, file_key, ref))

    record = %{
      "name" => meta.name,
      "media_type" => meta.media_type,
      "area" => meta.area,
      "visibility" => meta.visibility,
      "fingerprint" => fingerprint,
      "retain_until" => longest(previous && previous["retain_until"], meta[:retain_until]),
      "key" => Base.encode64(seal(file_key, network_key(scope), ref))
    }

    write(dir, ref <> ".json", JSON.encode!(record))
    {:ok, %{ref: ref, fingerprint: fingerprint}}
  end

  @impl true
  def get(scope, ref) do
    dir = network_dir(scope)

    with true <- ref_ok?(ref),
         %{} = meta <- read_meta(dir, ref),
         {:ok, sealed} <- File.read(Path.join(dir, ref <> ".bin")) do
      %{content: open(sealed, unwrap(scope, meta, ref), ref), meta: public(meta)}
    else
      _ -> nil
    end
  end

  # The metadata holds the only copy of the file key: removing it first makes the content unreadable.
  @impl true
  def shred(scope, ref) do
    if ref_ok?(ref) do
      dir = network_dir(scope)
      File.rm(Path.join(dir, ref <> ".json"))
      File.rm(Path.join(dir, ref <> ".bin"))
    end

    :ok
  end

  @impl true
  def list_expired(scope, now) do
    dir = network_dir(scope)

    case File.ls(dir) do
      {:ok, names} ->
        for name <- Enum.sort(names),
            String.ends_with?(name, ".json"),
            ref = String.replace_suffix(name, ".json", ""),
            meta = read_meta(dir, ref),
            expired?(meta["retain_until"], now),
            do: ref

      _ ->
        []
    end
  end

  @impl true
  def purge(scope) do
    File.rm_rf!(network_dir(scope))
    :ok
  end

  # -- files -----------------------------------------------------------------------

  defp ref_ok?(ref), do: is_binary(ref) and Regex.match?(@ref, ref)

  defp read_meta(dir, ref) do
    with true <- ref_ok?(ref),
         {:ok, json} <- File.read(Path.join(dir, ref <> ".json")) do
      JSON.decode!(json)
    else
      _ -> nil
    end
  end

  defp write(dir, name, data) do
    temp = Path.join(dir, ".#{name}.#{Base.encode16(:crypto.strong_rand_bytes(6))}")
    File.write!(temp, data, [:binary])
    File.chmod!(temp, 0o600)
    File.rename!(temp, Path.join(dir, name))
  end

  defp public(meta) do
    %{
      name: meta["name"],
      media_type: meta["media_type"],
      area: meta["area"],
      visibility: meta["visibility"],
      fingerprint: meta["fingerprint"],
      retain_until: meta["retain_until"] && elem(DateTime.from_iso8601(meta["retain_until"]), 1)
    }
  end

  defp longest(previous, nil), do: previous
  defp longest(nil, %DateTime{} = new), do: DateTime.to_iso8601(new)

  defp longest(previous, %DateTime{} = new) do
    {:ok, old, _} = DateTime.from_iso8601(previous)
    if DateTime.compare(new, old) == :gt, do: DateTime.to_iso8601(new), else: previous
  end

  defp expired?(nil, _now), do: false

  defp expired?(iso, now) do
    {:ok, at, _} = DateTime.from_iso8601(iso)
    DateTime.compare(at, now) != :gt
  end

  # -- keys and sealing ----------------------------------------------------------------

  defp config, do: Application.fetch_env!(:tejente_knowledge, __MODULE__)
  defp network_dir(scope), do: Path.join(config()[:dir], scope.network_id)

  defp network_key(scope),
    do: :crypto.mac(:hmac, :sha256, config()[:key], "knowledge-vault:" <> scope.network_id)

  defp unwrap(scope, meta, ref), do: open(Base.decode64!(meta["key"]), network_key(scope), ref)

  # iv (12) <> tag (16) <> ciphertext, bound to the ref.
  defp seal(plain, key, ref) do
    iv = :crypto.strong_rand_bytes(12)
    {cipher, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, plain, ref, true)
    iv <> tag <> cipher
  end

  defp open(<<iv::binary-12, tag::binary-16, cipher::binary>>, key, ref) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, cipher, ref, tag, false) do
      :error -> raise "vault file #{ref} cannot be opened"
      plain -> plain
    end
  end
end
