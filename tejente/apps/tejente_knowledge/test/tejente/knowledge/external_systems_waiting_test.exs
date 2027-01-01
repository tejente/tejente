defmodule Tejente.Knowledge.ExternalSystemsWaitingTest do
  # NI22 (SPRINT-182): the systems that came with an import and were never confirmed here, and whether a
  # workflow uses them.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.ExternalSystems.Application.Waiting
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Administrators
  alias Tejente.Knowledge.Test.NoticesWorld
  alias Tejente.Shared.Actor

  setup do
    w = Fixture.setup()
    Administrators.add(w.env, "u-marta", "marta", "marta@example.com")
    %{w: w, admin: Actor.user("u-marta", [])}
  end

  # as an import leaves a system: its values written and never confirmed here
  defp as_imported!(w, id) do
    system = w.d.external_systems.get(w.d.scope, id)

    waiting = %{
      system
      | waits_confirmation: true,
        draft: system.draft || system.confirmed,
        confirmed: nil
    }

    NoticesWorld.write(w.d, &w.d.external_systems.update(&1, waiting))
  end

  defp imported!(w, id, opts \\ []) do
    NoticesWorld.system!(w, id, Keyword.put(opts, :pending, true))
    as_imported!(w, id)
  end

  test "NI22 those that wait, and those a workflow uses", %{w: w, admin: admin} do
    # the workflow as it came: written while its systems were confirmed, where it was made
    NoticesWorld.system!(w, "extsys_phase")
    NoticesWorld.system!(w, "extsys_told")
    NoticesWorld.system!(w, "extsys_here", pending: true)

    [first | rest] = NoticesWorld.phases()

    NoticesWorld.workflow!(w, %{
      phases: [%{first | responsible: %{system: "extsys_phase"}} | rest],
      notifies: [NoticesWorld.asks("extsys_told", ["case.started"])]
    })

    as_imported!(w, "extsys_phase")
    as_imported!(w, "extsys_told")
    imported!(w, "extsys_free")
    imported!(w, "extsys_off", disabled: true)

    assert {:ok, %{waiting: waiting}} = Waiting.run(w.d, admin)

    assert Map.new(waiting, &{&1.id, &1.used?}) == %{
             "extsys_phase" => true,
             "extsys_told" => true,
             "extsys_free" => false
           }
  end

  test "NI22 only an administrator of the network is told", %{w: w} do
    imported!(w, "extsys_free")
    assert {:error, %DomainError{code: :forbidden}} = Waiting.run(w.d, Actor.user("u-pedro", []))
  end
end
