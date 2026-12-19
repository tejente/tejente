defmodule Tejente.Knowledge.Shared.Infrastructure.NoVault do
  @moduledoc "No vault configured: files cannot be kept (the disk vault is C2)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault

  @impl true
  def put(_scope, _content, _meta), do: {:error, :vault_unavailable}
  @impl true
  def get(_scope, _ref), do: nil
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
  def read(_content, _media_type), do: {:error, :reader_unavailable}
end

defmodule Tejente.Knowledge.Shared.Infrastructure.NoFetcher do
  @moduledoc "The server fetches no documents: callers send the file (ADR-026)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.SourceFetcher

  @impl true
  def fetch(_scope, location),
    do: {:unreachable, "this server does not fetch documents (#{location})"}
end
