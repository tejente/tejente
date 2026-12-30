defmodule Tejente.Knowledge.FormsPageTest do
  @moduledoc "FM22-FM26 (SPRINT-166): what the web pages of forms ask of the core."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormsWorld

  alias Tejente.Knowledge.Forms.Application.{
    Archive,
    Check,
    Desk,
    Open,
    Overview,
    Pause,
    Publish,
    Update
  }

  setup do: %{w: world()}

  defp open(w, actor, id), do: Open.run(w.d, actor, %{id: id})
  defp pause(w, id), do: Pause.run(w.d, "boss", %{request_id: req(), id: id})

  defp update(w, id, changes),
    do: Update.run(w.d, "writer", Map.merge(%{request_id: req(), id: id}, changes))

  defp code({:error, %{code: code}}), do: code

  defp overview(w, actor) do
    {:ok, overview} = Overview.run(w.d, actor, %{})
    overview
  end

  test "FM22 the page of a form gives any member its published version and nothing of the area",
       %{w: w} do
    id = published!(w, %{description: "Ask here", privacy: "Only HR reads it"})

    for actor <- ~w(outsider reader boss) do
      assert {:ok, view} = open(w, actor, id)

      assert Enum.sort(Map.keys(view)) ==
               [:description, :fields, :id, :name, :privacy, :version]

      assert %{id: ^id, version: 1, name: "Holidays", fields: [%{key: "name"} | _]} = view
    end

    # a draft of the next version is not shown, not even to who writes it
    {:ok, _} = update(w, id, %{name: "Holidays 2027"})
    assert {:ok, %{name: "Holidays", version: 1}} = open(w, "writer", id)
  end

  test "FM22 a draft, paused, archived or missing form answers everybody the same", %{w: w} do
    draft = draft!(w)
    paused = published!(w, %{area: "open"})
    {:ok, _} = pause(w, paused)
    archived = published!(w, %{area: "doors"})
    {:ok, _} = Archive.run(w.d, "boss", %{request_id: req(), id: archived})

    for actor <- ~w(outsider writer boss),
        id <- [draft, paused, archived, "form_99", "a\0b", <<255>>, nil] do
      assert code(open(w, actor, id)) == :not_found
    end
  end

  test "FM23 sending for a version that is no longer the published one is refused", %{w: w} do
    id = published!(w)
    {:ok, _} = update(w, id, %{name: "Holidays 2027"})
    {:ok, _} = publish(w, "boss", id)

    assert code(submit(w, "outsider", id, %{"name" => "Ana"}, %{version: 1})) == :form_changed
    assert overview(w, "boss").managed |> Enum.map(& &1.waiting) == [0]
    assert {:ok, _} = submit(w, "outsider", id, %{"name" => "Ana"}, %{version: 2})
  end

  test "FM23 forbidden data names its field", %{w: w} do
    id = published!(w)

    assert {:error, %{code: :forbidden_data, details: %{field: "why"}}} =
             submit(w, "outsider", id, %{"name" => "Ana", "why" => "12345678Z"})
  end

  test "FM24 the overview gives each member the forms to fill in and, to who decides, its own",
       %{w: w} do
    hidden_in_list = published!(w)
    listed = published!(w, %{area: "open", name: "Open one"})
    draft = draft!(w, %{area: "doors", name: "Draft one"})
    sent!(w, hidden_in_list)
    sent!(w, hidden_in_list)

    assert %{fill: [%{id: ^listed, name: "Open one"} = entry], managed: []} =
             overview(w, "outsider")

    assert Enum.sort(Map.keys(entry)) == [:id, :name]

    assert Enum.map(overview(w, "reader").fill, & &1.id) == [hidden_in_list, listed]
    assert overview(w, "reader").managed == []

    assert %{managed: managed} = overview(w, "boss")

    assert [
             %{
               id: ^hidden_in_list,
               state: :published,
               area: "hr",
               waiting: 2,
               since: %DateTime{}
             },
             %{id: ^listed, state: :published, waiting: 0},
             %{id: ^draft, state: :draft, waiting: 0}
           ] = managed
  end

  test "FM25 the desk of a form is only for who decides, with how many came today", %{w: w} do
    id = published!(w)
    sent!(w, id)

    assert {:ok,
            %{
              id: ^id,
              area: "hr",
              name: "Holidays",
              state: :published,
              visibility: :inherit,
              daily_limit: 100,
              sent_today: 1,
              version: 1
            }} = Desk.run(w.d, "boss", %{id: id})

    assert code(Desk.run(w.d, "writer", %{id: id})) == :forbidden
    assert code(Desk.run(w.d, "outsider", %{id: id})) == :not_found
  end

  test "FM26 resuming from the page puts no draft in force", %{w: w} do
    id = published!(w)
    resume = fn -> Publish.run(w.d, "boss", %{request_id: req(), id: id, resume: true}) end

    assert code(resume.()) == :invalid_transition
    {:ok, _} = pause(w, id)
    {:ok, _} = update(w, id, %{name: "Holidays 2027"})
    assert code(resume.()) == :draft_waiting
    assert {:ok, %{version: 1, state: :paused}} = Desk.run(w.d, "boss", %{id: id})
    assert {:ok, %{version: 2}} = publish(w, "boss", id)

    other = published!(w, %{area: "open"})
    {:ok, _} = pause(w, other)

    assert {:ok, %{state: :published, version: 1}} =
             Publish.run(w.d, "boss", %{request_id: req(), id: other, resume: true})
  end

  test "FM27 the check of each field says which ones are wrong and why" do
    fields = [
      %{key: "name", label: "Name", type: :short_text, required: true},
      %{key: "age", label: "Age", type: :number, required: false},
      %{key: "mail", label: "Mail", type: :email, required: true},
      %{key: "pick", label: "Pick", type: :option, required: false, options: ["a"]}
    ]

    assert Check.run(fields, %{
             "name" => String.duplicate("x", 201),
             "age" => "two",
             "pick" => "b"
           }) == %{"name" => :invalid, "age" => :invalid, "mail" => :required, "pick" => :invalid}

    assert Check.run(fields, %{"name" => "Ana", "mail" => "a@b.co", "age" => 3}) == %{}
  end
end
