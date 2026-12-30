defmodule Tejente.Shared.ReadGroup do
  @moduledoc """
  Marks that the calling process is inside a group of reads, which holds a database connection until it ends
  (PF38, ADR-149), so the edges of what leaves the server can refuse to run there (PF40).

  A group is opened by the adapter of the read group port of a context, never by hand. An adapter that calls
  something outside (a model, a judge, an embedder, a vault, a mailer, a webhook, a fetch) says so with
  `external!/1` before it calls. `config :tejente_shared, :external_in_read_group` is `:raise` in the tests;
  otherwise (`:log`) it is only written to the log, so a mistake never fails a request in production.
  """
  require Logger

  @key __MODULE__

  @doc "Runs `fun` marked as inside a group of reads; the mark of before comes back after it."
  @spec mark((-> result)) :: result when result: term()
  def mark(fun) do
    before = Process.put(@key, true)

    try do
      fun.()
    after
      if before, do: Process.put(@key, before), else: Process.delete(@key)
    end
  end

  @doc "Whether the calling process is inside a group of reads."
  @spec open?() :: boolean()
  def open?, do: Process.get(@key) == true

  @doc "To be called by what is about to call something outside the server, named by `what`."
  @spec external!(String.t()) :: :ok
  def external!(what) do
    if open?(),
      do: refuse("a call to #{what} inside a group of reads holds a database connection")

    :ok
  end

  defp refuse(message) do
    case Application.get_env(:tejente_shared, :external_in_read_group, :log) do
      :raise -> raise message
      _ -> Logger.warning(message)
    end
  end
end
