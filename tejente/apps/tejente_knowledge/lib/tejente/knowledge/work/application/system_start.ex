defmodule Tejente.Knowledge.Work.Application.SystemStart do
  @moduledoc """
  The work of a phase of an external system starts, by the system (XP4, ADR-143): when its notice is
  delivered, or, if it waited for other works then, when it stops waiting.
  """
  alias Tejente.Knowledge.ExternalSystems.Domain.PhaseCode
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, PhaseActor}
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Work.Domain.Work

  @doc "Starts an open work of a system, at `at`. One that cannot is left as it is."
  @spec start(Deps.t(), Tx.t(), Work.t(), map() | nil, DateTime.t()) :: :ok
  def start(%Deps{} = d, tx, %Work{state: :open, system: system} = work, c, at)
      when is_binary(system) do
    case Work.move(work, :in_progress, system, at, nil) do
      {:ok, moved} ->
        :ok = d.work.save(tx, moved)
        ctx = Context.new(d, PhaseActor.of(system))

        Context.emit(
          ctx,
          tx,
          "WorkStateChanged",
          "work:#{work.id}",
          work.area,
          %{to: :in_progress, reason: nil},
          %{case: c, work: moved}
        )

        :ok

      {:error, _} ->
        :ok
    end
  end

  def start(_d, _tx, _work, _case, _at), do: :ok

  @doc """
  Starts it when the notice of its phase was delivered and its code still lives: not after it ended, as when
  the system was disabled, nor past its 7 days.
  """
  @spec start_delivered(Deps.t(), Tx.t(), Work.t()) :: :ok
  def start_delivered(%Deps{} = d, tx, %Work{} = work) do
    now = Context.now(d)

    case d.deliveries.of_work(tx, work.id) do
      %{first_delivered_at: %DateTime{}, code_ended_at: nil, system_id: system, visit: visit} =
          delivery
      when system == work.system and visit == work.visit ->
        if DateTime.after?(PhaseCode.expires_at(delivery, now), now),
          do: start(d, tx, work, d.cases.get(tx, work.case_id), now),
          else: :ok

      _ ->
        :ok
    end
  end
end
