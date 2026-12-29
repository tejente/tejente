defmodule Tejente.Knowledge.ExternalSystems.Application.Names do
  @moduledoc """
  XP2: the names of the systems among some ids, for whoever reads the work or the case that carries them.
  Returns `%{names}`, by id; what is not the id of a system is left out.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, _actor, %{ids: ids}) do
    Context.run(fn ->
      names =
        for "extsys_" <> _ = id <- Enum.uniq(ids),
            system = d.external_systems.get(d.scope, id),
            into: %{},
            do: {id, system.name}

      %{names: names}
    end)
  end
end
