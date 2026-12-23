defmodule Tejente.Knowledge.Test.ScriptedVault do
  @moduledoc """
  A vault that fails at the call a test chooses, over the vault of the world. The script lives in the
  process of the test, which is where the use cases call the vault from. Stores (`put` and `put_stream`)
  are numbered from 1.

  Options of `script/2`: `fail` (the numbers that fail, or `:all`), `down` (how a store fails: it is given
  the store and answers for it; by default `{:error, :down}`), `after_put` (what runs after the store of a
  number, or `:every`, given what it answered) and `read` (what the stream of `open/2` becomes).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault

  @doc "The deps with this vault over theirs."
  def script(d, opts) do
    inner = if d.vault == __MODULE__, do: state().inner, else: d.vault
    Process.put(__MODULE__, %{inner: inner, puts: 0, opts: opts})
    %{d | vault: __MODULE__}
  end

  @doc "How many stores were asked for since the script was set."
  def puts, do: state().puts

  defp state, do: Process.get(__MODULE__)
  defp inner, do: state().inner

  defp numbered(store) do
    n = state().puts + 1
    Process.put(__MODULE__, %{state() | puts: n})
    %{inner: inner, opts: opts} = state()

    result =
      if fails?(opts[:fail], n),
        do: Keyword.get(opts, :down, fn _ -> {:error, :down} end).(fn -> store.(inner) end),
        else: store.(inner)

    hooks = Keyword.get(opts, :after_put, %{})
    hook = hooks[n] || hooks[:every]
    if hook, do: hook.(result)
    result
  end

  defp fails?(nil, _n), do: false
  defp fails?(:all, _n), do: true
  defp fails?(numbers, n), do: n in numbers

  @impl true
  def put(scope, content, meta), do: numbered(& &1.put(scope, content, meta))

  @impl true
  def put_stream(scope, source, meta, fingerprint),
    do: numbered(& &1.put_stream(scope, source, meta, fingerprint))

  @impl true
  def open(scope, ref) do
    with %{} = stored <- inner().open(scope, ref) do
      read = Keyword.get(state().opts, :read, & &1)
      %{stored | stream: read.(stored.stream)}
    end
  end

  @impl true
  def get(scope, ref), do: inner().get(scope, ref)
  @impl true
  def exists?(scope, ref), do: inner().exists?(scope, ref)
  @impl true
  def shred(scope, ref), do: inner().shred(scope, ref)
  @impl true
  def list_expired(scope, now), do: inner().list_expired(scope, now)
  @impl true
  def purge(scope), do: inner().purge(scope)
  @impl true
  def stage_open(scope, upload, number), do: inner().stage_open(scope, upload, number)
  @impl true
  def stage_write(handle, data), do: inner().stage_write(handle, data)
  @impl true
  def stage_close(handle), do: inner().stage_close(handle)
  @impl true
  def stage_abort(handle), do: inner().stage_abort(handle)
  @impl true
  def stage_parts(scope, upload), do: inner().stage_parts(scope, upload)
  @impl true
  def stage_stream(scope, upload, number), do: inner().stage_stream(scope, upload, number)
  @impl true
  def stage_drop(scope, upload), do: inner().stage_drop(scope, upload)
  @impl true
  def stage_sweep(scope, older_than), do: inner().stage_sweep(scope, older_than)
  @impl true
  def stage_bind(scope, upload, id), do: inner().stage_bind(scope, upload, id)
  @impl true
  def stage_drop_document(scope, id), do: inner().stage_drop_document(scope, id)
end
