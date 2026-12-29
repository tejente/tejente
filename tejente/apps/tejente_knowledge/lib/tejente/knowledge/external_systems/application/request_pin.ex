defmodule Tejente.Knowledge.ExternalSystems.Application.RequestPin do
  @moduledoc """
  XS4: another PIN for the values that wait for one. `cmd`: `id`, `ip` and `mail?`. Returns `%{delivery}`;
  the web sends the mail after this returned.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      admin = Support.admin!(d, actor)
      :ok = Context.writable!(d)
      :ok = Support.mail!(cmd[:mail?])
      pin = Support.new_pin(cmd[:ip])

      Support.transaction(d, &issue(d, &1, admin, cmd[:id], pin))
    end)
  end

  defp issue(d, tx, admin, id, pin) do
    system = Support.must(d, tx, id)

    if system.disabled or not ExternalSystem.needs_pin?(system),
      do: Context.fail!(:invalid_transition, "That system waits for no PIN")

    %{delivery: Support.issue!(d, tx, system, admin, pin)}
  end
end
