defmodule TejenteWeb.LogFilterTest do
  @moduledoc "OA9: the parameters Phoenix writes to the log never carry a secret."
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers

  @areas [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]

  setup_all do
    real_connections()
    start_server()
  end

  setup do
    on_exit(&stop_webhook_deliveries/0)
    network = create_network(unique("log"), @areas)
    {:ok, network: network, pedro: member(network, "pedro")}
  end

  test "OA9 the log at debug of an events/subscribe does not hold the signing secret", ctx do
    previous = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: previous) end)

    secret = "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))

    params = %{
      "name" => "knowledge.change",
      "arguments" => %{"area" => "projects"},
      "delivery" => %{"mode" => "webhook", "url" => start_receiver(self()), "secret" => secret}
    }

    log =
      capture_log([level: :debug], fn ->
        assert %{message: %{"result" => %{"id" => _}}} =
                 rpc(ctx.port, ctx.pedro, ctx.network, "events/subscribe", params, %{
                   "mcp-name" => "knowledge.change"
                 })

        assert_receive {:post, _verification, _}, 3_000
      end)

    lines = log |> String.split("\n") |> Enum.filter(&String.contains?(&1, "Parameters:"))

    assert Enum.any?(lines, &String.contains?(&1, ~s("delivery")))
    refute Enum.any?(lines, &String.contains?(&1, secret))
  end

  test "OA9 every secret parameter is filtered, nested ones too, and the rest stays readable" do
    secrets = ~w(secret client_secret client_assertion secret_value)
    readable = %{"url" => "https://x.example/hook", "name" => "a name", "method" => "a/method"}

    values = Map.new(secrets, &{&1, "invented-" <> &1})
    params = Map.merge(readable, values)
    hidden = Map.merge(readable, Map.new(secrets, &{&1, "[FILTERED]"}))

    assert Phoenix.Logger.filter_values(%{"top" => params, "list" => [%{"in" => params}]}) ==
             %{"top" => hidden, "list" => [%{"in" => hidden}]}

    assert Phoenix.Logger.filter_values(params) == hidden
  end
end
