defmodule Tejente.Knowledge.ExternalSystems.Application.Change do
  @moduledoc """
  XS7: changes a system. `cmd`: `id`, any of `name`, `url`, `areas` and `new_secret?`, plus `ip` and `mail?`.
  Another address, a new secret and wider areas wait for a PIN and a test, while the previous values go on; a
  name and narrower areas apply at once. A disabled system is sent no PIN. Returns `%{system, secret, delivery}`, the last two nil when there is
  no new secret or no PIN to send.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      admin = Support.admin!(d, actor)
      :ok = Context.writable!(d)
      changes = changes(d, cmd)
      pin = Support.new_pin(cmd[:ip])

      Support.transaction(d, &change(d, &1, admin, cmd, changes, pin))
    end)
  end

  defp changes(d, cmd) do
    Enum.reduce(cmd, %{}, fn
      {:name, name}, acc -> Map.put(acc, :name, Support.name!(name))
      {:url, url}, acc -> Map.put(acc, :url, url)
      {:areas, areas}, acc -> Map.put(acc, :areas, Support.areas!(d, areas))
      {:new_secret?, true}, acc -> Map.put(acc, :new_secret?, true)
      _other, acc -> acc
    end)
  end

  defp change(d, tx, admin, cmd, changes, pin) do
    system = Support.must(d, tx, cmd[:id])
    before = ExternalSystem.current(system)

    # the address the system already has is not asked whether it may be: only a new one is
    changes =
      case changes do
        %{url: url} ->
          if url == before.url, do: changes, else: %{changes | url: Support.url!(d, url)}

        _ ->
          changes
      end

    if name = changes[:name], do: :ok = Support.free_name!(d, tx, name, system.id)
    :ok = replaceable!(before, changes)

    {changed, asks} = ExternalSystem.change(system, changes)

    if changed == system do
      result(system, nil, nil)
    else
      :ok = d.external_systems.update(tx, changed)
      :ok = drop_narrowed(d, tx, changed)
      delivery = pin(d, tx, system, changed, admin, asks, cmd, pin)
      :ok = Support.log(d, tx, changed, :changed, admin.actor_id)
      result(changed, asks.secret, delivery)
    end
  end

  # XN10: an area taken away leaves at once, and with it what waited of it. What cannot be read is left
  # to the sender.
  defp drop_narrowed(d, tx, %{confirmed: %{url: url, areas: areas}} = system) when url != nil do
    case areas do
      :all ->
        :ok

      areas ->
        :ok = d.deliveries.end_codes(tx, {:system, system.id, areas}, Context.now(d))
        d.deliveries.drop_waiting(tx, system.id, areas, :area, Context.now(d))
    end
  end

  defp drop_narrowed(_d, _tx, _system), do: :ok

  # areas and the secret are sealed with the address: without reading it, only a new address writes them
  defp replaceable!(before, changes) do
    if Endpoint.unreadable?(before) and not Map.has_key?(changes, :url) and
         (Map.has_key?(changes, :new_secret?) or
            Map.get(changes, :areas, before.areas) != before.areas),
       do: Context.fail!(:unreadable, "The address cannot be read: write it again")

    :ok
  end

  # a PIN is good only for what it was sent for; a disabled system asks for it once it is enabled
  defp pin(d, tx, %{disabled: true} = system, _changed, _admin, _asks, _cmd, _pin) do
    :ok = d.external_systems.retire_pins(tx, system.id, Context.now(d))
    nil
  end

  defp pin(d, tx, _system, changed, admin, %{pin?: true}, cmd, pin) do
    :ok = Support.mail!(cmd[:mail?])
    Support.issue!(d, tx, changed, admin, pin)
  end

  defp pin(d, tx, system, changed, _admin, _asks, _cmd, _pin) do
    if system.draft && !changed.draft,
      do: :ok = d.external_systems.retire_pins(tx, system.id, Context.now(d))

    nil
  end

  defp result(system, secret, delivery),
    do: %{
      system: ExternalSystem.redact(system),
      secret: Support.wrap(secret),
      delivery: delivery
    }
end
