defmodule Tejente.Knowledge.Shared.Infrastructure.NoVault do
  @moduledoc "No vault configured: files cannot be kept (the disk vault is C2)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault

  @impl true
  def put(_scope, _content, _meta), do: {:error, :vault_unavailable}
  @impl true
  def put_stream(_scope, _source, _meta, _fingerprint), do: {:error, :vault_unavailable}
  @impl true
  def get(_scope, _ref), do: nil
  @impl true
  def open(_scope, _ref), do: nil
  @impl true
  def exists?(_scope, _ref), do: false
  @impl true
  def stage_open(_scope, _upload, _number), do: {:error, :vault_unavailable}
  @impl true
  def stage_write(_handle, _data), do: {:error, :vault_unavailable}
  @impl true
  def stage_close(_handle), do: {:error, :vault_unavailable}
  @impl true
  def stage_abort(_handle), do: :ok
  @impl true
  def stage_parts(_scope, _upload), do: %{}
  @impl true
  def stage_stream(_scope, _upload, _number), do: []
  @impl true
  def stage_drop(_scope, _upload), do: :ok
  @impl true
  def stage_sweep(_scope, _older_than), do: []
  @impl true
  def stage_bind(_scope, _upload, _document_id), do: :ok
  @impl true
  def stage_drop_document(_scope, _document_id), do: :ok
  @impl true
  def shred(_scope, _ref), do: :ok
  @impl true
  def list_expired(_scope, _now), do: []
  @impl true
  def purge(_scope), do: :ok
end

defmodule Tejente.Knowledge.Shared.Infrastructure.NoReader do
  @moduledoc "No document reader configured (the text reader is C2)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

  @impl true
  def types, do: Tejente.Knowledge.Shared.Infrastructure.TextReader.types()

  @impl true
  def check(_content, _media_type), do: :ok

  @impl true
  def read(_content, _media_type), do: {:error, :reader_unavailable}
end

defmodule Tejente.Knowledge.Shared.Infrastructure.NoFetcher do
  @moduledoc "The server fetches no documents: callers send the file (ADR-026)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.SourceFetcher

  @impl true
  def fetch(_scope, location),
    do: {:unreachable, "this server does not fetch documents (#{location})"}
end
