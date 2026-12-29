defmodule Tejente.Knowledge.Test.SystemPhaseWorld do
  @moduledoc """
  The world of the tests of the phases an external system does (ADR-143): `NoticesWorld`, with a workflow of
  three phases in `projects` whose second one is done by a system.
  """
  import Tejente.Knowledge.Test.NoticesWorld, only: [key: 1, workflow!: 2, system!: 3]

  alias Tejente.Knowledge.Cases.Application, as: Cases
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Work.Application, as: Works

  @doc "`Fixture` with `extsys_a` available in `projects` only, and `extsys_b` in every area."
  def world(opts \\ []) do
    w = Fixture.setup(opts)
    system!(w, "extsys_a", areas: ["projects"], name: "Builder")
    system!(w, "extsys_b", name: "Other")
    w
  end

  def phase(name, responsible, extra \\ %{}),
    do:
      Map.merge(
        %{
          name: name,
          responsible: responsible,
          closes: "Done when #{name} is.",
          work_title: "#{name} {case}"
        },
        extra
      )

  def phases(build \\ %{}) do
    [
      phase("plan", %{person: "pedro"}, %{next: "build"}),
      phase("build", %{system: "extsys_a"}, Map.merge(%{next: "review"}, build)),
      phase("review", %{person: "pedro"})
    ]
  end

  def delivery!(w, extra \\ %{}), do: workflow!(w, Map.merge(%{phases: phases()}, extra))

  def work!(%{d: d}, id, who \\ "marta") do
    {:ok, work} = Works.Get.run(d, who, %{id: id})
    work
  end

  def case!(%{d: d}, id, who \\ "marta") do
    {:ok, found} = Cases.Get.run(d, who, %{id: id})
    found
  end

  def close(%{d: d}, who, id, extra \\ %{}, opts \\ nil) do
    cmd =
      Map.merge(%{request_id: Fixture.req(), id: id, outcome: :done, reason: "Ready."}, extra)

    Works.Close.run(d, who, cmd, opts || key(who))
  end

  @doc "Closes the first phase: the id of the work of the system."
  def to_system!(w, %{work_id: id}) do
    {:ok, %{case: %{next_work_id: next}}} = close(w, "pedro", id)
    next
  end

  @doc "Sends what waits; the code of the last notice with links."
  def code!(%{d: d, env: env}) do
    {:ok, _} = Tejente.Knowledge.ExternalSystems.Application.Deliver.run(d)

    env
    |> Tejente.Knowledge.Test.InMemory.Sender.sent()
    |> Enum.map(&JSON.decode!(&1.body))
    |> Enum.filter(& &1["actions"])
    |> List.last()
    |> get_in(["actions", "code"])
  end
end
