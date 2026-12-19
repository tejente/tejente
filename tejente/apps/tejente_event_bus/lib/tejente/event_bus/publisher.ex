defmodule Tejente.EventBus.Publisher do
  @moduledoc false
  alias Tejente.EventBus.Config
  alias Tejente.EventBus.Schemas.{Delivery, DomainEvent}

  @spec publish(Config.t(), [struct()]) :: :ok | {:error, term()}
  def publish(_config, []), do: :ok

  def publish(%Config{repo: repo} = config, events) when is_list(events) do
    if repo.in_transaction?() do
      do_publish(config, events)
    else
      {:error, :not_in_transaction}
    end
  end

  defp do_publish(%Config{repo: repo, prefix: prefix} = config, events) do
    now = config.clock.utc_now()

    {event_rows, delivery_rows} =
      events
      |> Enum.map(fn %module{} = event ->
        id = Ecto.UUID.generate()

        event_row = %{
          id: id,
          name: module.name(),
          aggregate_id: to_string(module.aggregate_id(event)),
          payload: module.to_map(event),
          occurred_on: now
        }

        deliveries =
          for subscriber <- Config.subscribers_for(config, module) do
            %{
              event_id: id,
              subscriber: subscriber,
              status: "pending",
              attempts: 0,
              inserted_at: now,
              updated_at: now
            }
          end

        {event_row, deliveries}
      end)
      |> Enum.unzip()

    repo.insert_all(DomainEvent, event_rows, prefix: prefix)

    case List.flatten(delivery_rows) do
      [] ->
        :ok

      deliveries ->
        repo.insert_all(Delivery, deliveries, prefix: prefix)
        # Delivered by Postgres only when the surrounding transaction commits.
        repo.query!("SELECT pg_notify($1, $2)", [Config.channel(config), prefix])
        :ok
    end
  end
end
