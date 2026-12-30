defmodule Tejente.Knowledge.FormsRetireTest do
  @moduledoc "FM75-FM76 (ADR-150): the retirement of an area counts the submissions that hold their data."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormsWorld

  alias Tejente.Knowledge.Forms.Application.{LinkCreate, Mark, SubmitByLink}
  alias Tejente.Knowledge.Shared.Application.AreaUsage
  alias Tejente.Knowledge.Shared.Infrastructure.AreaRetirementSubscriber
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Env
  alias Tejente.KnowledgeContracts.{AreaRetirementConfirmed, AreaRetirementRejected}
  alias Tejente.NetworksContracts.AreaRetirementRequested

  setup do
    w = world()
    %{w: w, form: published!(w)}
  end

  defp answer(d) do
    test = self()

    event = %AreaRetirementRequested{
      network_id: Fixture.network(),
      area_id: "hr",
      actor_id: "ana"
    }

    :ok =
      AreaRetirementSubscriber.handle(event, d, fn events ->
        send(test, {:published, events}) && :ok
      end)

    assert_received {:published, [answer]}
    answer
  end

  defp mark(w, id, mark), do: Mark.run(w.d, "boss", %{request_id: req(), id: id, mark: mark})

  defp retiring(w),
    do: Env.update_net(w.d.scope, fn net -> put_in(net.areas["hr"].status, :retiring) end)

  test "FM75 submissions that hold their data block the retirement, in every state", %{
    w: w,
    form: form
  } do
    assert %{submissions: 0, empty?: true} = AreaUsage.run(w.d, "hr")
    assert %AreaRetirementConfirmed{} = answer(w.d)

    received = sent!(w, form)
    processed = sent!(w, form)
    spam = sent!(w, form)
    {:ok, _} = mark(w, processed, :process)
    {:ok, _} = mark(w, spam, :spam)

    assert %{submissions: 3, empty?: false} = AreaUsage.run(w.d, "hr")
    assert %AreaRetirementRejected{counts: %{"submissions" => 3}} = answer(w.d)
    assert %{submissions: 0} = AreaUsage.run(w.d, "open")

    # who decides empties it while the area is being retired, and then it is confirmed
    retiring(w)

    for id <- [received, processed, spam] do
      assert {:ok, %{state: :deleted}} = mark(w, id, :delete)
    end

    assert %{submissions: 0, empty?: true} = AreaUsage.run(w.d, "hr")
    assert %AreaRetirementConfirmed{} = answer(w.d)
  end

  test "FM75 a submission that comes in before the lock is counted under it", %{w: w, form: form} do
    sid = sent!(w, form)
    held = w.d.forms.get_submission(w.d.scope, sid)
    {:ok, _} = mark(w, sid, :delete)

    # one more commits while the answer waits for the area
    late = fn tx -> :ok = w.d.forms.save_submission(tx, %{held | id: "submission_late"}) end
    d = %{w.d | uow: __MODULE__.LateFirst}
    Process.put(:late, {w.d.uow, late})

    assert %AreaRetirementRejected{counts: %{"submissions" => 1}} = answer(d)
  end

  defmodule LateFirst do
    @moduledoc false
    def in_area(scope, area, work) do
      {uow, late} = Process.get(:late)

      uow.in_area(scope, area, fn tx ->
        late.(tx)
        work.(tx)
      end)
    end
  end

  test "FM76 a send that began before the retirement is refused under the lock", %{
    w: w,
    form: form
  } do
    {:ok, %{token: token}} =
      LinkCreate.run(w.d, "boss", %{request_id: req(), id: form, name: "Website"})

    # what the request loaded says the area is active; the network says it is not any more
    d = %{w.d | area_open_now: fn "hr" -> false end}

    assert {:error, %{code: :area_retiring}} = submit(%{w | d: d}, "boss", form)
    assert {:error, %{code: :not_found}} = submit(%{w | d: d}, "outsider", form)

    input = %{
      token: token.(),
      request_id: "abcdefgh12345678",
      version: 1,
      data: %{"name" => "Ana"}
    }

    assert {:error, %{code: :link_gone}} = SubmitByLink.run(d, input)
    assert %{submissions: 0} = AreaUsage.run(w.d, "hr")

    d = %{w.d | area_open_now: fn "hr" -> true end}
    assert {:ok, _} = SubmitByLink.run(d, input)
  end
end
