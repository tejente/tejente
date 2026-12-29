defmodule Tejente.Knowledge.Test.NoticesWorld do
  @moduledoc """
  The world of the tests of the notices to external systems (ADR-142): the studio of `Fixture`, systems
  written straight to their store, a workflow of three phases in `projects` and the moves of a case.
  """
  alias Tejente.Knowledge.Cases.Application.Start
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.{Propose, Revise}
  alias Tejente.Knowledge.Test.Fixture

  @secret "whsec_" <> Base.encode64(String.duplicate("k", 32))

  def secret, do: @secret

  @doc "Writes a system as a PIN and a test leave it; `opts`: `:areas`, `:url`, `:disabled`, `:draft`."
  def system!(%{d: d}, id, opts \\ []) do
    endpoint = %Endpoint{
      url: Keyword.get(opts, :url, "https://#{id}.example.com/hook"),
      secret: @secret,
      areas: Keyword.get(opts, :areas, :all)
    }

    pending? = Keyword.get(opts, :pending, false)

    system = %ExternalSystem{
      id: id,
      name: Keyword.get(opts, :name, "System " <> id),
      created_by: "marta",
      created_at: ~U[2026-12-10 09:00:00.000000Z],
      confirmed: if(!pending?, do: endpoint),
      draft: if(pending?, do: endpoint),
      disabled: Keyword.get(opts, :disabled, false)
    }

    write(d, &d.external_systems.insert(&1, system))
    id
  end

  def write(d, fun), do: d.uow.in_areas(d.scope, [], fun)

  def phases do
    [
      phase("analisis", "Analyse {case}", next: "planificacion"),
      phase("planificacion", "Plan {case}", next: "implementacion"),
      phase("implementacion", "Build {case}", blocked_exit: "planificacion")
    ]
  end

  defp phase(name, title, extra),
    do:
      Map.merge(
        %{
          name: name,
          responsible: %{person: "pedro"},
          closes: "Done when #{name} is.",
          work_title: title,
          work_description: "What #{name} asks of {case}."
        },
        Map.new(extra)
      )

  @doc "What `notifies` asks of a system: names, or `{name, phases}`."
  def asks(system, events) do
    events =
      Enum.map(events, fn
        {name, phases} -> %{event: name, phases: phases}
        name -> %{event: name}
      end)

    %{system: system, events: events}
  end

  def propose(%{d: d}, extra \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: Fixture.req(), area: "projects", name: "Delivery", phases: phases()},
        extra
      )

    Propose.run(d, "pedro", cmd)
  end

  def revise(%{d: d}, id, fields),
    do: Revise.run(d, "pedro", Map.merge(%{request_id: Fixture.req(), id: id}, fields))

  def approve!(%{d: d}, version_id, by \\ "marta") do
    cmd = %{request_id: Fixture.req(), ids: [version_id], action: :approve}
    {:ok, %{results: [%{ok: true}]}} = Decide.run(d, by, cmd)
  end

  def workflow!(w, extra \\ %{}) do
    {:ok, created} = propose(w, extra)
    approve!(w, created.version_id)
    created
  end

  def start!(%{d: d}, name \\ "Acme") do
    {:ok, started} =
      Start.run(d, "marta", %{request_id: Fixture.req(), area: "projects", name: name})

    started
  end

  def key(who), do: %{key: who, key_id: who, available: [who]}

  def close!(%{d: d}, id, reason \\ "Ready.") do
    cmd = %{request_id: Fixture.req(), id: id, outcome: :done, reason: reason}
    {:ok, result} = Works.Close.run(d, "pedro", cmd, key("pedro"))
    result.case[:next_work_id]
  end

  def update!(%{d: d}, id, fields) do
    cmd = Map.merge(%{request_id: Fixture.req(), id: id}, fields)
    {:ok, result} = Works.Update.run(d, "pedro", cmd, key("pedro"))
    result
  end
end
