defmodule Tejente.Knowledge.ExternalSystems.Application.Unanswered do
  @moduledoc """
  XP11 (ADR-143): who decides in the area is sent a handoff when the notice of a phase will bring no answer:
  it was not delivered in its 48 hours, or was dropped, or its code ended (7 days, the system disabled or
  without the area) while the work is still that system's and it did not say it is blocked.

  Run by the sender of notices. The notice is marked in the transaction of the handoff, so it is sent once by
  notice however many servers run; one that cannot be sent is tried again an hour later.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.PhaseWork
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Application.Notify

  require Logger

  @retry_seconds 3600

  @spec run(Deps.t()) :: :ok
  def run(%Deps{} = d) do
    now = Context.now(d)
    {d, unanswered} = Deps.deciding(d, & &1.deliveries.unanswered(&1.scope, now))
    Enum.each(unanswered, &settle(d, &1, now))
  end

  defp settle(d, delivery, now) do
    work = d.work.get(d.scope, delivery.work_id)
    c = d.cases.get(d.scope, delivery.case_id)

    if PhaseWork.held?(delivery, work, c) and work.state != :blocked,
      do: tell(d, delivery, work, c, now),
      else: d.uow.in_areas(d.scope, [], &d.deliveries.handed_off(&1, delivery, now))
  end

  defp tell(d, delivery, work, c, now) do
    owner = Context.must_area(d, c.area).owner
    system = d.external_systems.get(d.scope, delivery.system_id)
    name = (system && system.name) || delivery.system_id

    cmd = %{
      request_id: "external:#{delivery.id}:#{delivery.generation}:unanswered",
      to: owner,
      work_id: work.id,
      text:
        "El sistema «#{name}» no ha respondido a la fase «#{work.phase}» del caso " <>
          "«#{c.name}» (#{c.id}) y su aviso ya no sirve. Puedes cerrar, bloquear o asignar el " <>
          "trabajo, o pedírselo otra vez (workflow case-resend)."
    }

    opts = %{
      members: Notify.holders(d, owner, work),
      still: &d.deliveries.handed_off(&1, delivery, now)
    }

    case Send.run_as_system(d, cmd, opts) do
      {:ok, _} ->
        :ok

      # another server told it first
      {:error, %{code: :conflict}} ->
        :ok

      {:error, %{code: code}} ->
        Logger.warning("external phase handoff not sent: #{code} #{delivery.id}")
        # it waits its turn again, so the ones behind it are told meanwhile
        later = DateTime.add(now, @retry_seconds, :second)
        d.uow.in_areas(d.scope, [], &d.deliveries.postpone(&1, delivery, later))
    end
  end
end
