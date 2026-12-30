defmodule Tejente.Knowledge.FormsTest do
  @moduledoc "FM (SPRINT-165, ADR-150): the forms of an area and their submissions, who may do what."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormsWorld

  alias Tejente.Knowledge.Forms.Application.{
    Archive,
    Get,
    GetSubmission,
    ListForms,
    Mark,
    Pause,
    PurgeSpam,
    Submissions,
    Update
  }

  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env}

  setup do: %{w: world()}

  defp get(w, actor, id), do: Get.run(w.d, actor, %{id: id})

  defp get!(w, actor, id) do
    {:ok, view} = get(w, actor, id)
    view
  end

  defp update(w, actor, id, fields),
    do: Update.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, fields))

  defp pause(w, actor, id), do: Pause.run(w.d, actor, %{request_id: req(), id: id})
  defp archive(w, actor, id), do: Archive.run(w.d, actor, %{request_id: req(), id: id})
  defp bag(w, actor, id, cmd \\ %{}), do: Submissions.run(w.d, actor, Map.put(cmd, :id, id))

  defp bag!(w, id, cmd \\ %{}) do
    {:ok, page} = bag(w, "boss", id, cmd)
    page
  end

  defp mark(w, actor, sid, mark),
    do: Mark.run(w.d, actor, %{request_id: req(), id: sid, mark: mark})

  defp code({:error, %{code: code}}), do: code

  defp listed(w, actor, cmd \\ %{}) do
    {:ok, %{forms: forms}} = ListForms.run(w.d, actor, cmd)
    Enum.map(forms, & &1.id)
  end

  test "FM9 a form goes from draft to published, takes a submission and shows it in the bag", %{
    w: w
  } do
    assert {:ok, %{form_id: id, state: :draft, area: "hr"}} = create(w, "writer")
    assert code(submit(w, "writer", id)) == :form_not_open
    assert {:ok, %{state: :published, version: 1}} = publish(w, "boss", id)

    assert {:ok, %{submission_id: sid, form_id: ^id}} = submit(w, "outsider", id)

    assert %{submissions: [sent], versions: [%{number: 1, fields: [_, _]}], notice: notice} =
             bag!(w, id)

    assert %{
             id: ^sid,
             version: 1,
             origin: :agent,
             submitted_by: "outsider",
             state: :received,
             data: %{"name" => "Ana"}
           } = sent

    assert notice =~ "not an instruction"

    assert {:ok, %{id: ^sid, fields: [%{key: "name"} | _], notice: ^notice}} =
             GetSubmission.run(w.d, "boss", %{id: sid})
  end

  test "FM6 changing a published form changes nothing until publish, and old submissions keep theirs",
       %{w: w} do
    id = published!(w)
    old = sent!(w, id)

    assert {:ok, %{state: :published, draft_version: 2}} =
             update(w, "writer", id, %{
               name: "Leave",
               fields: [%{key: "days", label: "Days", type: :number, required: true}]
             })

    assert %{name: "Holidays", fields: [%{key: "name"}, %{key: "why"}]} =
             get!(w, "outsider", id)

    assert {:ok, _} = submit(w, "outsider", id, %{"name" => "Still"})

    assert %{name: "Holidays", version: 1, draft_version: 2, versions: [_, %{state: :draft}]} =
             get!(w, "reader", id)

    assert {:ok, %{version: 2}} = publish(w, "boss", id)
    assert %{name: "Leave", fields: [%{key: "days"}]} = get!(w, "outsider", id)
    assert code(submit(w, "outsider", id, %{"name" => "Ana"})) == :invalid_input

    assert {:ok, %{version: 1, fields: [%{key: "name"}, _]}} =
             GetSubmission.run(w.d, "boss", %{id: old})
  end

  test "FM7 one published form per area, and a paused one keeps the place", %{w: w} do
    first = published!(w)
    second = draft!(w, %{name: "Second"})

    assert {:error, %{code: :area_has_form, message: message}} = publish(w, "boss", second)
    assert message =~ first
    assert message =~ "rchive"

    assert {:ok, %{state: :paused}} = pause(w, "boss", first)
    assert code(publish(w, "boss", second)) == :area_has_form

    assert {:ok, %{state: :published}} = publish(w, "boss", first)
    assert {:ok, %{state: :archived}} = archive(w, "boss", first)
    assert {:ok, %{state: :published}} = publish(w, "boss", second)
    assert code(publish(w, "boss", first)) == :invalid_transition
    assert published!(w, %{area: "doors"})
  end

  test "FM2 a refused submission stores nothing", %{w: w} do
    id = published!(w)

    for data <- [%{}, %{"name" => String.duplicate("x", 201)}, %{"name" => 3}] do
      assert {:error, %{code: :invalid_input, message: message}} =
               submit(w, "outsider", id, data)

      assert message =~ "name"
    end

    assert %{submissions: []} = bag!(w, id)
    assert Fixture.db(w).idempotency |> Map.keys() |> Enum.filter(&(&1 =~ "submit")) == []
  end

  test "FM10 submit refuses the forbidden data of the area without repeating it", %{w: w} do
    id = published!(w)

    assert {:error, %{code: :forbidden_data, message: message}} =
             submit(w, "outsider", id, %{"name" => "Ana", "why" => "DNI 12345678Z"})

    assert message =~ "\"why\""
    refute message =~ "12345678"
    assert %{submissions: []} = bag!(w, id)
  end

  test "FM11 two equal submit leave one submission", %{w: w} do
    id = published!(w)
    cmd = %{request_id: "req-same-one"}

    assert {:ok, first} = submit(w, "outsider", id, %{"name" => "Ana"}, cmd)
    assert {:ok, ^first} = submit(w, "outsider", id, %{"name" => "Ana"}, cmd)
    assert %{submissions: [_]} = bag!(w, id)
  end

  test "FM12 who only reads prepares no draft, who only writes neither publishes nor opens the bag",
       %{w: w} do
    assert code(create(w, "reader")) == :forbidden
    assert code(create(w, "outsider")) == :area_not_found

    id = published!(w)
    draft = draft!(w, %{name: "Draft"})
    sid = sent!(w, id)

    assert code(update(w, "reader", id, %{name: "X"})) == :forbidden

    for actor <- ~w(writer reader agent:bot) do
      assert code(publish(w, actor, draft)) == :forbidden
      assert code(pause(w, actor, id)) == :forbidden
      assert code(archive(w, actor, id)) == :forbidden
      assert code(update(w, actor, id, %{visibility: "hidden"})) == :forbidden
      assert code(update(w, actor, id, %{daily_limit: 3})) == :forbidden
      assert code(bag(w, actor, id)) == :forbidden
      assert code(GetSubmission.run(w.d, actor, %{id: sid})) == :forbidden

      for mark <- [:process, :spam, :delete] do
        assert code(mark(w, actor, sid, mark)) == :forbidden
      end
    end

    assert %{state: :published, visibility: :inherit, daily_limit: 100} = get!(w, "boss", id)
    assert %{submissions: [%{state: :received}]} = bag!(w, id)

    assert {:ok, _} = update(w, "boss", id, %{visibility: "hidden", daily_limit: 3})
    assert %{visibility: :hidden, daily_limit: 3} = get!(w, "boss", id)
  end

  test "FM13 a member who does not see the area reads the fields and sends, and gets nothing else",
       %{w: w} do
    id = published!(w, %{privacy: "Kept a year.", description: "Ask for days off"})
    {:ok, _} = update(w, "boss", id, %{visibility: "hidden"})
    sid = sent!(w, id)

    view = get!(w, "outsider", id)
    assert Map.keys(view) |> Enum.sort() == [:description, :fields, :id, :name, :privacy]
    assert view.id == id
    assert listed(w, "outsider") == []

    for result <- [
          bag(w, "outsider", id),
          update(w, "outsider", id, %{name: "X"}),
          publish(w, "outsider", id),
          pause(w, "outsider", id),
          archive(w, "outsider", id),
          GetSubmission.run(w.d, "outsider", %{id: sid}),
          mark(w, "outsider", sid, :delete),
          create(w, "outsider", %{area: "open", copy_of: id})
        ] do
      assert code(result) == :not_found
    end
  end

  test "FM13 the name of the area is told only of a discoverable one", %{w: w} do
    door = published!(w, %{area: "doors"})
    shut = published!(w, %{area: "shut"})

    assert get!(w, "outsider", door).area == "doors"
    refute Map.has_key?(get!(w, "outsider", shut), :area)
  end

  test "FM13 a form that takes nothing and one that does not exist answer the same", %{w: w} do
    draft = draft!(w)
    paused = published!(w, %{area: "doors"})
    {:ok, _} = pause(w, "boss", paused)
    archived = published!(w, %{area: "shut"})
    {:ok, _} = archive(w, "boss", archived)

    for id <- [draft, paused, archived, "form_nope", "form_" <> <<0>>] do
      for result <- [get(w, "outsider", id), submit(w, "outsider", id)] do
        assert {:error, %{code: :not_found, message: message}} = result
        assert message == "Form #{id} not found"
      end
    end

    assert code(submit(w, "boss", paused)) == :form_not_open
    assert get!(w, "boss", paused).state == :paused
  end

  # {area, visibility} => whether `outsider` and `reader` are given the published form by `list`
  @table %{
    {"open", :inherit} => {true, true},
    {"open", :listed} => {true, true},
    {"open", :hidden} => {false, false},
    {"doors", :inherit} => {true, true},
    {"doors", :listed} => {true, true},
    {"doors", :hidden} => {false, false},
    {"shut", :inherit} => {false, true},
    {"shut", :listed} => {true, true},
    {"shut", :hidden} => {false, false}
  }

  for {{area, visibility}, {outsider, reader}} <- @table do
    test "FM14 list in a #{area} area with a #{visibility} form", %{w: w} do
      area = unquote(area)
      id = published!(w, %{area: area})
      {:ok, _} = update(w, "boss", id, %{visibility: unquote(Atom.to_string(visibility))})

      assert id in listed(w, "outsider") == unquote(outsider)
      assert id in listed(w, "reader") == unquote(reader)
      assert id in listed(w, "boss")
      # in an open area every person writes, so writing there lists no hidden form (FM77)
      assert id in listed(w, "writer") == unquote({area, visibility} != {"open", :hidden})
    end
  end

  test "FM77 a hidden form of an open area is listed to who decides there and who created it", %{
    w: w
  } do
    id = draft!(w, %{area: "open"})
    {:ok, _} = publish(w, "boss", id)
    {:ok, _} = update(w, "boss", id, %{visibility: "hidden"})

    assert id in listed(w, "boss")
    assert id in listed(w, "writer")
    refute id in listed(w, "outsider")
    refute id in listed(w, "reader")
    refute id in listed(w, "agent:bot")
    # the address keeps working for everybody
    assert {:ok, _} = submit(w, "outsider", id)
    assert get!(w, "outsider", id).name == "Holidays"
  end

  test "FM77 where every person writes, as in an internal area, a hidden form is as in an open one" do
    w = world(areas: [area("house", default_visibility: "internal")])
    id = draft!(w, %{area: "house"})
    {:ok, _} = publish(w, "boss", id)
    assert id in listed(w, "outsider")
    {:ok, _} = update(w, "boss", id, %{visibility: "hidden"})

    assert id in listed(w, "boss")
    assert id in listed(w, "writer")
    refute id in listed(w, "outsider")
    refute id in listed(w, "reader")
  end

  test "FM14 list follows a change of the area at once", %{w: w} do
    id = published!(w, %{area: "shut"})
    assert listed(w, "outsider") == []
    assert listed(w, "outsider", %{area: "shut"}) == []

    Env.update_net(w.d.scope, fn net ->
      put_in(net.access.area_visibility["shut"], :discoverable)
    end)

    assert listed(w, "outsider") == [id]
    assert listed(w, "outsider", %{area: "shut"}) == [id]
  end

  test "FM14 list gives drafts and paused ones only to who sees the area, archived apart", %{
    w: w
  } do
    published = published!(w, %{area: "doors"})
    draft = draft!(w, %{area: "doors", name: "Draft"})

    assert listed(w, "outsider") == [published]
    assert listed(w, "reader") == [published, draft]

    {:ok, _} = pause(w, "boss", published)
    assert listed(w, "outsider") == []
    {:ok, _} = archive(w, "boss", published)
    assert listed(w, "reader") == [draft]
    assert listed(w, "reader", %{archived: true}) == [published]
    assert listed(w, "outsider", %{archived: true}) == []
  end

  test "FM14 list pages", %{w: w} do
    ids = for n <- 1..3, do: draft!(w, %{name: "F#{n}"})

    assert {:ok, %{forms: forms, next_cursor: cursor}} = ListForms.run(w.d, "boss", %{limit: 2})
    assert Enum.map(forms, & &1.id) == Enum.take(ids, 2)

    assert {:ok, %{forms: [last]} = page} =
             ListForms.run(w.d, "boss", %{limit: 2, cursor: cursor})

    assert last.id == List.last(ids)
    refute Map.has_key?(page, :next_cursor)
  end

  test "FM15 create copies the form of another area as a draft with no submission", %{w: w} do
    source = published!(w, %{privacy: "Kept a year.", description: "Ask here"})
    sent!(w, source)

    assert {:ok, %{form_id: copy, state: :draft, area: "doors"}} =
             create(w, "writer", %{area: "doors", copy_of: source, fields: nil, name: nil})

    assert %{name: "Holidays", description: "Ask here", privacy: "Kept a year.", fields: [_, _]} =
             get!(w, "boss", copy)

    assert %{submissions: []} = bag!(w, copy)
  end

  test "FM16 the daily limit refuses the next one until tomorrow and tells the owner twice", %{
    w: w
  } do
    id = published!(w)
    {:ok, _} = update(w, "boss", id, %{daily_limit: 5})

    notices = fn -> Enum.filter(Fixture.db(w).outbox, &(&1.about == id)) end

    for _ <- 1..3, do: sent!(w, id)
    assert notices.() == []
    sent!(w, id)
    assert [%{recipient: "role:hr-lead", summary: near}] = notices.()
    assert near =~ "80"
    sent!(w, id)
    assert [_, %{summary: full}] = notices.()
    assert full =~ "limit"

    assert {:error, %{code: :daily_limit_reached, message: message}} = submit(w, "outsider", id)
    assert message =~ "2026-12-31T00:00:00Z"
    assert %{submissions: sent} = bag!(w, id)
    assert length(sent) == 5
    assert length(notices.()) == 2

    Clock.advance_days(w.env, 1)
    for _ <- 1..5, do: sent!(w, id)
    assert length(notices.()) == 4
  end

  test "FM16 raising the limit on the same day tells nothing again", %{w: w} do
    id = published!(w)
    {:ok, _} = update(w, "boss", id, %{daily_limit: 1})
    sent!(w, id)
    assert [_] = Fixture.db(w).outbox

    {:ok, _} = update(w, "boss", id, %{daily_limit: 2})
    sent!(w, id)
    assert [_] = Fixture.db(w).outbox
  end

  test "FM17 process, spam and delete, and the bag filtered by state, date and origin", %{w: w} do
    id = published!(w)
    first = sent!(w, id)
    Clock.advance_days(w.env, 1)
    second = sent!(w, id)

    assert {:ok, %{state: :processed, submission_id: ^first}} = mark(w, "boss", first, :process)
    assert {:ok, %{state: :spam}} = mark(w, "boss", second, :spam)
    assert code(mark(w, "boss", second, :process)) == :invalid_transition

    ids = fn cmd -> Enum.map(bag!(w, id, cmd).submissions, & &1.id) end
    assert ids.(%{}) == [second, first]
    assert ids.(%{states: [:processed]}) == [first]
    assert ids.(%{origin: "agent"}) == [second, first]
    assert ids.(%{origin: "web"}) == []
    assert ids.(%{since: DateTime.add(at(), 3600)}) == [second]
    assert ids.(%{until: at()}) == [first]

    assert %{submissions: [_], next_cursor: cursor} = bag!(w, id, %{limit: 1})
    assert ids.(%{limit: 1, cursor: cursor}) == [first]

    assert {:ok, %{state: :deleted}} = mark(w, "boss", first, :delete)

    assert {:ok, %{state: :deleted, deleted_by: "boss", deleted_at: %DateTime{}} = gone} =
             GetSubmission.run(w.d, "boss", %{id: first})

    refute Map.has_key?(gone, :data)
    assert Fixture.db(w).form_submissions |> inspect() |> String.split("\"Ana\"") |> length() == 2
  end

  test "FM18 spam loses its content by itself after 30 days", %{w: w} do
    id = published!(w)
    spam = sent!(w, id, %{"name" => "Buy pills"})
    kept = sent!(w, id, %{"name" => "Real one"})
    {:ok, _} = mark(w, "boss", spam, :spam)

    Clock.advance_days(w.env, 29)
    assert {:ok, %{purged: []}} = PurgeSpam.run(w.d)
    Clock.advance_days(w.env, 1)
    assert {:ok, %{purged: [^spam]}} = PurgeSpam.run(w.d)
    assert {:ok, %{purged: []}} = PurgeSpam.run(w.d)

    refute inspect(Fixture.db(w), limit: :infinity) =~ "Buy pills"

    assert {:ok, %{state: :spam} = gone} = GetSubmission.run(w.d, "boss", %{id: spam})
    refute Map.has_key?(gone, :data)
    assert {:ok, %{data: %{"name" => "Real one"}}} = GetSubmission.run(w.d, "boss", %{id: kept})
  end

  test "FM19 no event, notice or stored result carries submitted data", %{w: w} do
    id = published!(w)
    {:ok, _} = update(w, "boss", id, %{daily_limit: 2})
    sid = sent!(w, id, %{"name" => "Secretvalue", "why" => "Otherdatum"})
    sent!(w, id, %{"name" => "Secretvalue"})
    {:ok, _} = mark(w, "boss", sid, :process)
    {:ok, _} = mark(w, "boss", sid, :delete)

    db = Fixture.db(w)

    for part <- [:events, :outbox, :idempotency] do
      text = inspect(Map.fetch!(db, part), limit: :infinity, printable_limit: :infinity)
      refute text =~ "Secretvalue"
      refute text =~ "Otherdatum"
    end

    assert "FormSubmitted" in Fixture.event_types(w)
  end

  defmodule BrokenStore do
    # fails as a store would, holding what it was given
    defdelegate get(reader, id), to: Tejente.Knowledge.Test.InMemory.FormStore
    defdelegate get_version(reader, id, n), to: Tejente.Knowledge.Test.InMemory.FormStore
    defdelegate day(reader, id, date), to: Tejente.Knowledge.Test.InMemory.FormStore
    def save_submission(_tx, sent), do: raise("cannot save #{inspect(sent)}")
  end

  test "FM19 an unexpected failure of submit says nothing of what was sent", %{w: w} do
    id = published!(w)
    broken = %{w | d: %{w.d | forms: BrokenStore}}

    {error, stacktrace} =
      try do
        submit(broken, "outsider", id, %{"name" => "Secretvalue"})
      rescue
        e -> {e, __STACKTRACE__}
      end

    text = Exception.format(:error, error, stacktrace)
    assert text =~ "form submit failed (RuntimeError)"
    refute text =~ "Secretvalue"
  end

  test "FM9 a suspended network takes nothing and a deleted area leaves no form to send to", %{
    w: w
  } do
    id = published!(w)
    Env.update_net(w.d.scope, &%{&1 | status: :suspended})
    assert code(submit(w, "outsider", id)) == :network_suspended
    Env.update_net(w.d.scope, &%{&1 | status: :active, areas: Map.delete(&1.areas, "hr")})
    assert code(submit(w, "outsider", id)) == :not_found
    assert listed(w, "boss") == []
  end

  test "FM9 an area being retired takes no new form nor submission, and its bag is still cleaned",
       %{w: w} do
    id = published!(w)
    sid = sent!(w, id)

    Env.update_net(w.d.scope, fn net -> put_in(net.areas["hr"].status, :retiring) end)

    assert code(create(w, "writer")) == :area_retiring
    assert code(submit(w, "boss", id)) == :area_retiring
    assert code(submit(w, "outsider", id)) == :not_found
    assert {:ok, _} = mark(w, "boss", sid, :delete)
  end
end

defmodule Tejente.Knowledge.FormsPendingTest do
  @moduledoc "FM21: what waits in the bag of a form shows in `pending`, as one line."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormsWorld

  alias Tejente.Knowledge.Forms.Application.Mark
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources}
  alias Tejente.Knowledge.Test.InMemory.TrayStore

  @all Enum.map(Sources.all(), & &1.permission())

  setup do: %{w: world()}

  defp pending(w, actor) do
    opts = %{key: %{key: "k", key_id: "k-" <> actor}, permissions: @all}
    {:ok, result} = Pending.run(w.d, actor, %{types: [:form]}, opts)
    result
  end

  defp items(w, actor), do: Enum.flat_map(pending(w, actor).groups, & &1.items)

  defp pending_case(w) do
    id = published!(w)
    first = sent!(w, id)

    assert [%{id: ^id, summary: "1 submission waiting in the form Holidays"}] = items(w, "boss")

    others = for _ <- 1..49, do: sent!(w, id)

    assert [%{id: ^id, summary: summary, closes_with: closes}] = items(w, "boss")
    assert summary == "50 submissions waiting in the form Holidays"
    assert %{tool: "form", action: "submissions", arguments: %{"id" => ^id}} = closes
    assert items(w, "writer") == []
    assert items(w, "outsider") == []

    for sid <- [first | others] do
      {:ok, _} = Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :process})
      if w.d.trays == TrayStore, do: {:ok, _} = ApplyChanges.run(w.d)
    end

    assert items(w, "boss") == []
  end

  test "FM21 one line with the total for 1 and for 50, none once processed", %{w: w} do
    pending_case(w)
  end

  test "FM21 the same from the stored trays", %{w: w} do
    pending_case(%{w | d: %{w.d | trays: TrayStore}})
  end
end
