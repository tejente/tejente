defmodule Tejente.Knowledge.Test.FormCasesWorld do
  @moduledoc """
  `FormsWorld` with workflows (SPRINT-167): every area has its own, approved by `boss`, who owns them all;
  `writer` holds `role:writer`, the responsible of the first phase unless said otherwise.
  """
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Forms.Application.{Create, Publish, Submit}
  alias Tejente.Knowledge.Test.{FormsWorld, NoticesWorld}
  alias Tejente.Knowledge.Workflows.Application.{Archive, Propose}

  defdelegate req, to: FormsWorld

  def world(opts \\ []), do: FormsWorld.world(opts)

  def fields do
    [
      %{key: "name", label: "Name", type: :short_text, required: true},
      %{key: "why", label: "Why", type: :long_text},
      %{key: "when", label: "When", type: :date},
      %{key: "mail", label: "Mail", type: :email},
      %{key: "phone", label: "Phone", type: :phone}
    ]
  end

  def phases(first \\ %{}) do
    [
      Map.merge(
        %{
          name: "Ask",
          responsible: %{role: "role:writer"},
          closes: "Asked",
          work_title: "Ask {case}",
          work_description: "About {case}.",
          next: "Do"
        },
        first
      ),
      %{name: "Do", responsible: %{person: "writer"}, closes: "Done", work_title: "Do {case}"}
    ]
  end

  def workflow!(w, area, phases, notifies \\ []) do
    {:ok, created} =
      Propose.run(w.d, "boss", %{
        request_id: req(),
        area: area,
        name: "Requests",
        phases: phases,
        notifies: notifies
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "boss", %{request_id: req(), ids: [created.version_id], action: :approve})

    created.workflow_id
  end

  def archive!(w, workflow_id) do
    {:ok, _} =
      Archive.run(w.d, "boss", %{request_id: req(), id: workflow_id, reason: "Replaced"})
  end

  @doc "An external system allowed in `area`, its id."
  def system!(w, area), do: NoticesWorld.system!(w, "extsys_" <> area, areas: [area])

  @doc "A published form of `area` whose submissions open cases; `destination` adds to the workflow."
  def form!(w, workflow_id, destination \\ %{}, area \\ "hr") do
    {:ok, %{form_id: id}} =
      Create.run(w.d, "boss", %{
        request_id: req(),
        area: area,
        name: "Holidays",
        fields: fields(),
        destination: Map.put(destination, :workflow_id, workflow_id)
      })

    {:ok, _} = Publish.run(w.d, "boss", %{request_id: req(), id: id})
    id
  end

  def submit(w, actor, form, data \\ %{"name" => "Zyxname"}, extra \\ %{}, opts \\ %{}),
    do:
      Submit.run(
        w.d,
        actor,
        Map.merge(%{request_id: req(), id: form, data: data}, extra),
        opts
      )

  @doc "The stored submission of `id`."
  def stored(w, id), do: w.d.forms.get_submission(w.d.scope, id)

  def cases(w), do: w.d.cases.list(w.d.scope, %{})
end
