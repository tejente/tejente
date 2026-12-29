defmodule Tejente.Knowledge.ExternalSystems.Application.Register do
  @moduledoc """
  XS1, XS3: registers a system as pending and keeps a PIN for the address of the administrator. `cmd`: `name`,
  `url`, `areas` (`:all` or a list), `ip` and `mail?` (whether the network can send mail). Returns
  `%{system, secret, delivery}`: `secret` is a function, the only time the signing secret leaves; the web
  sends the mail after this returned.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @max_systems 20

  def max_systems, do: @max_systems

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      admin = Support.admin!(d, actor)
      :ok = Context.writable!(d)
      :ok = Support.mail!(cmd[:mail?])
      name = Support.name!(cmd[:name])
      url = Support.url!(d, cmd[:url])
      areas = Support.areas!(d, cmd[:areas])
      pin = Support.new_pin(cmd[:ip])

      system =
        ExternalSystem.new(
          Context.next_id(d, "extsys"),
          name,
          url,
          areas,
          admin.actor_id,
          Context.now(d)
        )

      delivery = Support.transaction(d, &insert(d, &1, system, admin, pin))

      %{
        system: ExternalSystem.redact(system),
        secret: Support.wrap(system.draft.secret),
        delivery: delivery
      }
    end)
  end

  defp insert(d, tx, system, admin, pin) do
    if length(d.external_systems.list(tx)) >= @max_systems,
      do: Context.fail!(:limit_reached, "A network has at most #{@max_systems} systems")

    :ok = Support.free_name!(d, tx, system.name, system.id)
    :ok = d.external_systems.insert(tx, system)
    delivery = Support.issue!(d, tx, system, admin, pin)
    :ok = Support.log(d, tx, system, :registered, admin.actor_id)
    delivery
  end
end
