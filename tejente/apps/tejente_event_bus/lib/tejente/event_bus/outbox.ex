defmodule Tejente.EventBus.Outbox do
  @moduledoc """
  Defines the outbox of a context:

      defmodule <Ctx>.Shared.Infrastructure.Outbox do
        use Tejente.EventBus.Outbox, otp_app: :tejente_<ctx>, repo: <Ctx>.Shared.Infrastructure.Repo, prefix: "<ctx>"
      end

      # config/config.exs
      config :tejente_<ctx>, <Ctx>.Shared.Infrastructure.Outbox, subscribers: [SubscriberA, SubscriberB]

  The module is the context's `Tejente.Shared.EventBus` adapter (`publish/1`) and a
  child spec that starts its consumers (add it to the context supervision tree
  after the repo).
  """
  defmacro __using__(opts) do
    otp_app = Keyword.fetch!(opts, :otp_app)
    repo = Keyword.fetch!(opts, :repo)
    prefix = Keyword.fetch!(opts, :prefix)

    quote do
      @behaviour Tejente.Shared.EventBus

      @doc false
      def config,
        do:
          Tejente.EventBus.Config.build(
            __MODULE__,
            unquote(otp_app),
            unquote(repo),
            unquote(prefix)
          )

      @impl Tejente.Shared.EventBus
      def publish(events), do: Tejente.EventBus.Publisher.publish(config(), events)

      def child_spec(_opts) do
        %{
          id: __MODULE__,
          start: {Tejente.EventBus.Supervisor, :start_link, [__MODULE__]},
          type: :supervisor
        }
      end
    end
  end
end
