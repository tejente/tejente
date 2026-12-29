defmodule Tejente.Knowledge.Test.NoticesWorld do
  @moduledoc """
  The world of the tests of the notices to external systems (ADR-142): the studio of `Fixture`, systems
  written straight to their store, a workflow of three phases in `projects` and the moves of a case.
  """
  alias Tejente.Knowledge.Cases.Application.Start
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.{Propose, Revise}

  @secret "whsec_" <> Base.encode64(String.duplicate("k", 32))

  def secret, do: @secret

  @doc "Writes a system as a PIN and a test leave it; `opts`: `:areas`, `:url`, `:disabled`, `:pending`, `:name`."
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

defmodule Tejente.Knowledge.Test.NoticeEdge do
  @moduledoc "What the edge knows of a network, fixed: its name, the names of members and the address of a case."
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.NoticeEdge

  @names %{"marta" => "Marta Ruiz", "pedro" => "Pedro Gil", "ana" => "Ana"}

  @impl true
  def network(scope), do: %{id: scope.network_id, name: "Acme Studio"}

  @impl true
  def names(_scope), do: @names

  @impl true
  def base_url(_scope), do: "https://tejente.example.com"

  @impl true
  def case_link(scope, case_id),
    do: "https://tejente.example.com/n/#{scope.network_id}/cases/#{case_id}"
end

defmodule Tejente.Knowledge.Test.NoticeItems do
  @moduledoc "Things written straight to their stores, to hang from a case or from its works."
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Test.NoticesWorld
  alias Tejente.Knowledge.Work.Domain.{Work, WorkNote}

  @at ~U[2026-12-10 10:00:00.000000Z]

  defp write(%{d: d}, fun), do: NoticesWorld.write(d, fun)

  def entity!(w, id, area, name, extra \\ []) do
    entity =
      struct!(
        %Entity{
          id: id,
          area: area,
          type: "client",
          kind: :generic,
          name: name,
          author: "marta",
          created_at: @at,
          updated_at: @at
        },
        extra
      )

    write(w, &w.d.entities.save(&1, entity))
    id
  end

  def link!(w, entity_id, work_id) do
    write(w, &w.d.entities.add_link(&1, entity_id, :work, work_id))
  end

  def claim!(w, id, area, text, extra \\ []) do
    claim =
      struct!(
        %Claim{
          id: id,
          area: area,
          text: text,
          state: :active,
          author: "marta",
          owner: "role:partner",
          visibility: "internal"
        },
        extra
      )

    write(w, &w.d.claims.save(&1, claim))
    id
  end

  def work!(w, id, area, title, extra \\ []) do
    work =
      struct!(
        %Work{
          id: id,
          area: area,
          title: title,
          author: "marta",
          created_at: @at,
          updated_at: @at
        },
        extra
      )

    write(w, &w.d.work.save(&1, work))
    id
  end

  def note!(w, work_id, n, text, author \\ "pedro") do
    note = %WorkNote{
      id: "note_#{work_id}_#{n}",
      work_id: work_id,
      n: n,
      author: author,
      text: text,
      at: @at
    }

    write(w, &w.d.work_notes.add(&1, note))
  end

  def pointer!(w, id, area, name, destination, extra \\ []) do
    pointer =
      struct!(
        %Pointer{
          id: id,
          area: area,
          name: name,
          description: "Where #{name} lives.",
          destination: destination,
          proposer: "marta",
          created_at: @at,
          updated_at: @at,
          state: :active
        },
        extra
      )

    write(w, &w.d.pointers.save(&1, pointer))
    id
  end

  def gap!(w, id, area, question) do
    gap = %Gap{id: id, area: area, question: question, requesters: ["marta"], count: 1}
    write(w, &w.d.gaps.save(&1, gap))
    id
  end

  def document!(w, id, area, title, extra \\ []) do
    document =
      struct!(%Document{id: id, area: area, title: title, depositor: "marta"}, extra)

    write(w, &w.d.documents.save(&1, document))
    id
  end

  @doc "Hangs `{type, id}` from the case, history and all, as `case-attach` leaves it."
  def attach!(w, case_id, refs) do
    write(w, fn tx ->
      c =
        Enum.reduce(refs, w.d.cases.get(tx, case_id), fn {type, id}, c ->
          {:ok, c, _} = Case.attach(c, type, id, "marta", @at)
          c
        end)

      w.d.cases.save(tx, c)
    end)
  end
end
