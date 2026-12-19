defmodule Tejente.Knowledge.Documents.Application.Viewer do
  @moduledoc "An actor as the document rules see it, for one area."
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def of(%Deps{} = d, actor, area) do
    %{
      id: actor.id,
      roles: actor.roles,
      sees_area?: Context.can_see_area?(d, actor, area),
      owner?: d.access.can_decide?(d.scope, actor, area, "share"),
      now: Context.now(d)
    }
  end
end
