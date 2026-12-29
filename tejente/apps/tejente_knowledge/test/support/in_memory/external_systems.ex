defmodule Tejente.Knowledge.Test.InMemory.SystemStore do
  @moduledoc "External systems in memory."
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.SystemStore

  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def insert(tx, system), do: put(tx, system)

  @impl true
  def update(tx, system), do: put(tx, system)

  defp put(tx, system) do
    Env.update_db(tx, &%{&1 | external_systems: OMap.put(&1.external_systems, system.id, system)})
  end

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).external_systems, id)

  @impl true
  def list(r), do: OMap.values(Env.db(r).external_systems)

  @impl true
  def add_pin(tx, pin) do
    :ok = retire_pins(tx, pin.system_id, pin.inserted_at)
    full = Map.merge(pin, %{attempts: 0, used_at: nil})

    Env.update_db(tx, fn db ->
      %{db | external_system_pins: OMap.put(db.external_system_pins, pin.id, full)}
    end)
  end

  @impl true
  def retire_pins(tx, system_id, now) do
    Env.update_db(tx, fn db ->
      pins =
        db.external_system_pins
        |> OMap.values()
        |> Enum.filter(&(&1.system_id == system_id and &1.used_at == nil))
        |> Enum.reduce(db.external_system_pins, &OMap.put(&2, &1.id, %{&1 | used_at: now}))

      %{db | external_system_pins: pins}
    end)
  end

  @impl true
  def purge_pins(tx, before) do
    Env.update_db(tx, fn db ->
      pins =
        db.external_system_pins
        |> OMap.values()
        |> Enum.filter(&(DateTime.compare(&1.inserted_at, before) == :lt))
        |> Enum.reduce(db.external_system_pins, &OMap.delete(&2, &1.id))

      %{db | external_system_pins: pins}
    end)
  end

  @impl true
  def count_pins(r, by, value, since) do
    field = Map.fetch!(%{system: :system_id, email: :email, ip: :ip_hash}, by)

    r
    |> pins()
    |> Enum.count(
      &(Map.fetch!(&1, field) == value and DateTime.compare(&1.inserted_at, since) != :lt)
    )
  end

  defp pins(r), do: OMap.values(Env.db(r).external_system_pins)

  @impl true
  def claim_attempt(tx, system_id, requester, now, max) do
    Env.get_and_update_db(tx, fn db ->
      live =
        Enum.find(
          OMap.values(db.external_system_pins),
          &live?(&1, system_id, requester, now, max)
        )

      if live do
        pins =
          OMap.put(db.external_system_pins, live.id, %{live | attempts: live.attempts + 1})

        {{:ok, Map.take(live, [:id, :salt, :pin_hash])}, %{db | external_system_pins: pins}}
      else
        {:error, db}
      end
    end)
  end

  @impl true
  def live_pin?(r, system_id, requester, now, max),
    do: Enum.any?(pins(r), &live?(&1, system_id, requester, now, max))

  defp live?(pin, system_id, requester, now, max),
    do:
      pin.system_id == system_id and pin.requester == requester and pin.used_at == nil and
        pin.attempts < max and DateTime.compare(pin.expires_at, now) == :gt

  @impl true
  def use_pin(tx, id, now) do
    Env.update_db(tx, fn db ->
      pin = OMap.get(db.external_system_pins, id)

      %{
        db
        | external_system_pins: OMap.put(db.external_system_pins, id, %{pin | used_at: now})
      }
    end)
  end

  @impl true
  def log(tx, entry),
    do: Env.update_db(tx, &%{&1 | external_system_history: &1.external_system_history ++ [entry]})

  @impl true
  def history(r, system_id) do
    Env.db(r).external_system_history
    |> Enum.filter(&(&1.system_id == system_id))
    |> Enum.reverse()
  end
end

defmodule Tejente.Knowledge.Test.InMemory.Sender do
  @moduledoc """
  A sender that records and calls nothing. `answer/2` sets what comes back and `on_send/2` what happens while
  a message is out. Like the real one, it takes `https` only.
  """
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.Sender

  alias Tejente.Knowledge.Test.InMemory.Env

  def answer(env, answer), do: Env.update(env, &put_in(&1, [:webhooks, :answer], answer))
  def on_send(env, fun), do: Env.update(env, &put_in(&1, [:webhooks, :on_send], fun))
  def sent(env), do: Env.get(env, &Enum.reverse(&1.webhooks.sent))

  @impl true
  def accepts?(_scope, url), do: String.starts_with?(url, "https://")

  @impl true
  def deliver(%{handle: env}, message) do
    {answer, on_send} =
      Env.get_and_update(env, fn s ->
        {{s.webhooks.answer, s.webhooks.on_send},
         %{s | webhooks: %{s.webhooks | sent: [message | s.webhooks.sent], on_send: nil}}}
      end)

    if on_send, do: on_send.()
    answer
  end
end

defmodule Tejente.Knowledge.Test.InMemory.Administrators do
  @moduledoc "Who administers, set by the test. An agent key is refused by the use cases before asking."
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.Administrators

  alias Tejente.Knowledge.Test.InMemory.Env

  def add(env, user_id, actor_id, email),
    do: Env.update(env, &put_in(&1, [:admins, user_id], %{actor_id: actor_id, email: email}))

  def remove(env, user_id), do: Env.update(env, &%{&1 | admins: Map.delete(&1.admins, user_id)})

  @impl true
  def find(%{handle: env}, actor) do
    case Env.get(env, & &1.admins[actor.id]) do
      nil -> :error
      admin -> {:ok, admin}
    end
  end
end
