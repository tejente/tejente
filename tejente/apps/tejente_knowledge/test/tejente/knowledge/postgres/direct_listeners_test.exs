defmodule Tejente.Knowledge.Postgres.DirectListenersTest do
  # `DATABASE_DIRECT_URL`: the listeners of the context skip the pooled `DATABASE_URL`.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Infrastructure.PendingTrays.Listener
  alias Tejente.Knowledge.Shared.Infrastructure.{EventNotifier, Repo}
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    config = Repo.config()

    # another database of the same server stands for the direct connection
    Application.put_env(
      :tejente_event_bus,
      :direct_database_url,
      "ecto://#{config[:username]}:#{config[:password]}@#{config[:hostname]}:#{config[:port]}/postgres"
    )

    on_exit(fn -> Application.delete_env(:tejente_event_bus, :direct_database_url) end)
  end

  defp listening(channel) do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = 'postgres' AND query LIKE $1",
        [~s(%LISTEN "#{channel}"%)]
      )

    count
  end

  test "the event notifier LISTENs through the direct URL" do
    before = listening("tejente_events")
    start_supervised!({EventNotifier, on_event: fn _ -> :ok end})
    assert listening("tejente_events") == before + 1
  end

  test "the pending trays listener LISTENs through the direct URL" do
    before = listening("tejente_pending")
    start_supervised!({Listener, poll_ms: 60_000})
    assert listening("tejente_pending") == before + 1
  end
end
