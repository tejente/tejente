defmodule Tejente.Knowledge.Exports.Application.Request do
  @moduledoc """
  Asks for the whole export of the network (EX1): one at a time, so asking while one is prepared answers that
  one. A new one leaves the ready one in place until it is ready itself. A suspended network takes it: an
  export writes no content. A node whose background jobs are off refuses: nothing there would prepare it.
  """
  alias Tejente.Knowledge.Exports.Application.{Access, Drop}
  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), term()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor), do: Context.run(fn -> request(d, actor) end)

  defp request(d, actor) do
    by = Access.admin!(d, actor)

    if d.exports_off,
      do:
        Context.fail!(
          :exports_off,
          "Exports are not prepared on this server: its background jobs are off " <>
            "(TEJENTE_JOBS_INTERVAL=0). Ask whoever runs it"
        )

    now = Context.now(d)
    export = Export.new(Context.next_id(d, "export"), by, now)
    event = %{export_id: export.id, action: :requested, by: by, at: now}

    case d.exports.create(d.scope, export, event) do
      {:preparing, current} ->
        Export.view(current, now)

      {:ok, export} ->
        # what failed before has nothing more to say
        for %{state: :failed} = old <- d.exports.list(d.scope), do: Drop.run(d, old)
        :ok = d.export_notifier.requested(d.scope, actor, by)
        Export.view(export, now)
    end
  end
end
