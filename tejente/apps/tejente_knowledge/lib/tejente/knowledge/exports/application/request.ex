defmodule Tejente.Knowledge.Exports.Application.Request do
  @moduledoc """
  Asks for the whole export of the network (EX1): one at a time, so asking while one is prepared answers that
  one. A new one leaves the ready one in place until it is ready itself. A suspended network takes it: an
  export writes no content. A node whose background jobs are off refuses: nothing there would prepare it.

  With a password (NX19) the file is sealed with it. What is kept is the key derived from it, sealed (NX21).
  One with a password is refused while another is prepared (NX22): its password would not be this one.
  """
  alias Tejente.Knowledge.Exports.Application.{Access, Drop}
  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), term(), String.t() | nil) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor, password \\ nil),
    do: Context.run(fn -> request(d, actor, password) end)

  defp request(d, actor, password) do
    by = Access.admin!(d, actor)

    if d.exports_off,
      do:
        Context.fail!(
          :exports_off,
          "Exports are not prepared on this server: its background jobs are off " <>
            "(TEJENTE_JOBS_INTERVAL=0). Ask whoever runs it"
        )

    now = Context.now(d)
    id = Context.next_id(d, "export")
    export = %{Export.new(id, by, now) | protection: protection(d, id, password)}
    event = %{export_id: export.id, action: :requested, by: by, at: now}

    case d.exports.create(d.scope, export, event) do
      {:preparing, current} ->
        unless is_nil(export.protection),
          do:
            Context.fail!(
              :password_in_progress,
              "Another export is being prepared, and this password was not used: ask again once it ends"
            )

        Export.view(current, now)

      {:ok, export} ->
        # what failed before has nothing more to say
        for %{state: :failed} = old <- d.exports.list(d.scope), do: Drop.run(d, old)
        :ok = d.export_notifier.requested(d.scope, actor, by)
        Export.view(export, now)
    end
  end

  defp protection(_d, _id, password) when password in [nil, ""], do: nil

  defp protection(d, id, password) do
    case d.package_seal.lock(password, Export.seal_context(d.scope.network_id, id)) do
      {:ok, lock} -> lock
      {:error, {:password, reason}} -> refused!(reason)
    end
  end

  defp refused!(:too_short),
    do: Context.fail!(:password_too_short, "The password is too short")

  defp refused!(:too_long), do: Context.fail!(:password_too_long, "The password is too long")
  defp refused!(:invalid), do: Context.fail!(:password_invalid, "The password is not text")
end
