defmodule Tejente.EventBus.DirectConnection do
  @moduledoc """
  The connection that needs a session with Postgres: `LISTEN` and the migrations.

  `DATABASE_URL` may point to a pooler in transaction mode, where neither works, so both use
  `DATABASE_DIRECT_URL` (`config :tejente_event_bus, direct_database_url: url`). Without it they use
  the repo's own configuration, that is `DATABASE_URL`.
  """

  alias Postgrex.Notifications

  @reconnect_ms 1_000

  @doc "The direct URL, or `nil` when there is none."
  def url, do: Application.get_env(:tejente_event_bus, :direct_database_url)

  @doc """
  Options of `repo` for a connection of its own, outside its pool.

  The direct URL takes the place of the repo's URL before Ecto parses it, so nothing of the
  pooled one (host, port, `ssl`, ...) is left over.
  """
  def config(repo) do
    case url() do
      nil ->
        repo.config()

      url ->
        {:ok, config} =
          Ecto.Repo.Supervisor.init_config(:runtime, repo, repo.config()[:otp_app], url: url)

        config
    end
  end

  @doc """
  A connection of its own that LISTENs on `channels` for the calling process, linked to it.

  While Postgres refuses connections (a restart) it keeps trying every second and then listens again,
  also when it cannot connect at the start. Ending instead would make each failed start count for the
  supervisor, which gives up after three and takes the node with it. What is notified meanwhile is lost:
  whoever needs all of it also polls.
  """
  @spec listen(module(), [String.t()]) :: {:ok, pid()} | {:error, term()}
  def listen(repo, channels) do
    options = [name: nil, auto_reconnect: true, reconnect_backoff: @reconnect_ms]

    with {:ok, pid} <- Notifications.start_link(Keyword.merge(config(repo), options)) do
      # `:eventually` when it is not connected yet: it listens as soon as it is
      for channel <- channels, do: {_ok_or_eventually, _ref} = Notifications.listen(pid, channel)
      {:ok, pid}
    end
  end

  @doc """
  Runs `fun` while `repo`, not started yet, is configured with the direct URL: for
  `Ecto.Migrator.with_repo/3`, which takes no connection options.
  """
  def with_repo_url(repo, fun) do
    case url() do
      nil ->
        fun.()

      url ->
        app = repo.config()[:otp_app]
        previous = Application.fetch_env!(app, repo)
        Application.put_env(app, repo, Keyword.put(previous, :url, url))

        try do
          fun.()
        after
          Application.put_env(app, repo, previous)
        end
    end
  end
end
