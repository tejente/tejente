defmodule Mix.Tasks.EventBus.Consume do
  @shortdoc "Delivers due events of an outbox synchronously"
  @moduledoc """
      mix event_bus.consume --outbox <Ctx>.Shared.Infrastructure.Outbox [--subscriber name]

  Useful for scripts, one-off recoveries and environments without consumers.
  """
  use Mix.Task
  use Boundary, top_level?: true, deps: [Tejente.EventBus]

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [outbox: :string, subscriber: :string])
    Application.put_env(:tejente_event_bus, :start_consumers, false)
    Mix.Task.run("app.start")

    outbox = Module.concat([Keyword.fetch!(opts, :outbox)])
    result = Tejente.EventBus.drain(outbox, Keyword.take(opts, [:subscriber]))
    Mix.shell().info("#{inspect(outbox)}: #{result.done} done, #{result.failed} failed")
  end
end
