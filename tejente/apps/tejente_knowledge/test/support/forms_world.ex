defmodule Tejente.Knowledge.Test.FormsWorld do
  @moduledoc """
  The world of the tests of forms: `hr`, that only its people see (the owner `boss`, who decides; `writer`
  and `reader` by their cells), `open`, `doors` (discoverable) and `shut` (invisible); `outsider` is a member
  of none of the closed ones.
  """
  alias Tejente.Knowledge.Forms.Application.{Create, Publish, Submit}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture

  @at ~U[2026-12-30 10:00:00Z]

  def at, do: @at

  def area(id, policy \\ []) do
    %Area{
      id: id,
      owner: "role:hr-lead",
      policy: Fixture.policy([level: :open, default_visibility: "role:hr"] ++ policy)
    }
  end

  def actors do
    [
      %{id: "boss", kind: :person, roles: ["role:hr-lead"]},
      %{id: "writer", kind: :person, roles: ["role:writer"]},
      %{id: "reader", kind: :person, roles: ["role:reader"]},
      %{id: "outsider", kind: :person, roles: ["role:employee"]},
      %{id: "agent:bot", kind: :agent, roles: ["role:writer"]}
    ]
  end

  def world(opts \\ []) do
    areas =
      [area("hr", forbidden_data: ["national_id"]), area("open"), area("doors"), area("shut")] ++
        Keyword.get(opts, :areas, [])

    cells =
      for area <- ~w(hr doors shut),
          {role, level} <- [{"role:writer", :write}, {"role:reader", :read}],
          into: %{},
          do: {{role, area}, level}

    Fixture.setup(
      now: @at,
      areas: areas,
      actors: actors(),
      access: %{
        role_cells: cells,
        area_visibility: %{"open" => :open, "doors" => :discoverable, "shut" => :invisible},
        closed_areas: ["shut"]
      }
    )
  end

  def fields do
    [
      %{key: "name", label: "Name", type: :short_text, required: true},
      %{key: "why", label: "Why", type: :long_text}
    ]
  end

  def req, do: Fixture.req()

  def create(w, actor, extra \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "hr", name: "Holidays", fields: fields()},
        extra
      )

    Create.run(w.d, actor, cmd)
  end

  def draft!(w, extra \\ %{}) do
    {:ok, %{form_id: id}} = create(w, "writer", extra)
    id
  end

  def publish(w, actor, id), do: Publish.run(w.d, actor, %{request_id: req(), id: id})

  @doc "A published form of `area`, by who owns every area."
  def published!(w, extra \\ %{}) do
    {:ok, %{form_id: id}} = create(w, "boss", extra)
    {:ok, _} = publish(w, "boss", id)
    id
  end

  def submit(w, actor, id, data \\ %{"name" => "Ana"}, extra \\ %{}),
    do: Submit.run(w.d, actor, Map.merge(%{request_id: req(), id: id, data: data}, extra))

  def sent!(w, id, data \\ %{"name" => "Ana"}) do
    {:ok, %{submission_id: sid}} = submit(w, "outsider", id, data)
    sid
  end
end
