defmodule TejenteWeb.ListenPlug do
  @moduledoc """
  `GET /n/:network/listen` (MC17, MC20): holds the request until a handoff starts waiting for the
  key of the listen token, at most `wait_ms`, and answers only `{"received": true|false}`. The
  request process is the listener: it subscribes to the network's events before it looks, so one
  that arrives in between is not lost, and nothing is stored. It takes no other credential (MC21).
  """
  @behaviour Plug

  import Plug.Conn

  alias TejenteWeb.{Listen, ListenToken, PubSubRelay}

  # the waiting requests, to count those of one key
  @waits TejenteWeb.ListenWaits
  @max_waiting 3

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "GET", path_info: ["n", network, "listen"]} = conn, _opts),
    do: conn |> listen(network) |> halt()

  def call(conn, _opts), do: conn

  defp listen(conn, network) do
    case claims(conn, network) do
      {:ok, claims} -> limited(conn, claims)
      {:error, :expired} -> answer(conn, 410, %{error: "expired"})
      {:error, :invalid} -> refuse(conn)
    end
  end

  defp claims(conn, network) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, %{network: ^network} = claims} <- ListenToken.verify(token) do
      {:ok, claims}
    else
      {:error, :expired} -> {:error, :expired}
      _ -> {:error, :invalid}
    end
  end

  # Registered before counting, so two that arrive together cannot both take the last place.
  defp limited(conn, claims) do
    {:ok, _} = Registry.register(@waits, claims.key_id, nil)

    try do
      if length(Registry.lookup(@waits, claims.key_id)) > @max_waiting,
        do: answer(conn, 429, %{error: "too_many_waiting"}),
        else: wait(conn, claims)
    after
      Registry.unregister(@waits, claims.key_id)
    end
  end

  # Bandit may serve another request in this process: the subscription and its messages go with it.
  defp wait(conn, claims) do
    :ok = PubSubRelay.subscribe(claims.network)

    try do
      case await(claims, now() + setting(:wait_ms, 50_000)) do
        {:ok, received?} -> answer(conn, 200, %{received: received?})
        :error -> refuse(conn)
      end
    after
      Phoenix.PubSub.unsubscribe(TejenteWeb.PubSub, PubSubRelay.topic(claims.network))
      drain()
    end
  end

  defp await(claims, deadline) do
    drain()

    case Listen.received(claims) do
      {:ok, false} -> idle(claims, deadline)
      other -> other
    end
  end

  # Looks again on each network notice, and now and then in case the notifier is down.
  defp idle(%{network: network} = claims, deadline) do
    left = max(deadline - now(), 0)

    receive do
      {:network_changed, ^network} -> await(claims, deadline)
      {:domain_event, _} -> idle(claims, deadline)
    after
      min(left, setting(:recheck_ms, 15_000)) ->
        if now() >= deadline, do: {:ok, false}, else: await(claims, deadline)
    end
  end

  # Only the messages of the subscription: the process has others that are not ours.
  defp drain do
    receive do
      {:network_changed, _} -> drain()
      {:domain_event, _} -> drain()
    after
      0 -> :ok
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp setting(key, default),
    do: :tejente_web |> Application.get_env(:listen, []) |> Keyword.get(key, default)

  defp refuse(conn), do: answer(conn, 401, %{error: "invalid_token"})

  defp answer(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, JSON.encode!(body))
  end
end
