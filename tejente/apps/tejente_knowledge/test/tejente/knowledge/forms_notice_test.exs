defmodule Tejente.Knowledge.FormsNoticeTest do
  @moduledoc "FM51: a system that is told of a case a form opened gets the submission, composed when sent."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormCasesWorld

  alias Tejente.Knowledge.ExternalSystems.Application.Deliver
  alias Tejente.Knowledge.ExternalSystems.Domain.NoticeBody
  alias Tejente.Knowledge.ExternalSystems.Domain.NoticeBody.Submitted
  alias Tejente.Knowledge.Forms.Application.{Archive, Create, Mark, Publish}
  alias Tejente.Knowledge.Test.InMemory.{Env, Sender}
  alias Tejente.Knowledge.Work.Application.AddNote

  setup do
    w = world()
    system = system!(w, "hr")

    wf =
      workflow!(w, "hr", phases(), [%{system: system, events: [%{event: "case.started"}]}])

    form = form!(w, wf, %{highlights: ["why"]})
    {:ok, w: Map.put(w, :workflow, wf), form: form}
  end

  defp sent_bodies(w) do
    {:ok, _} = Deliver.run(w.d)
    w.env |> Sender.sent() |> Enum.map(& &1.body)
  end

  # everything the network keeps, but the submissions
  defp kept(w),
    do: w.d.scope |> Env.db() |> Map.delete(:form_submissions) |> inspect(limit: :infinity)

  @data %{"name" => "Zyxname", "why" => "Zyxwhy", "mail" => "zyx@example.com"}

  test "FM51 the notice carries the whole submission marked as data from outside", %{
    w: w,
    form: form
  } do
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form, @data)
    refute kept(w) =~ "Zyx"

    assert [body] = sent_bodies(w)
    assert %{"case" => %{"submission" => submission}} = JSON.decode!(body)
    assert submission["id"] == sid
    assert submission["form_id"] == form
    assert submission["notice"] =~ "data from outside"

    assert Enum.map(submission["data"], &{&1["label"], &1["value"]}) |> Enum.take(2) == [
             {"Name", "Zyxname"},
             {"Why", "Zyxwhy"}
           ]

    # what was sent goes as it was sent, addresses included
    assert List.last(submission["data"])["value"] == "zyx@example.com"
    refute kept(w) =~ "Zyx"
  end

  test "FM51 XN7 only the values keep their addresses: labels and notes lose them", %{
    w: w,
    form: old
  } do
    {:ok, _} = Archive.run(w.d, "boss", %{request_id: req(), id: old})

    fields = [
      %{key: "mail", label: "Write to label@example.com", type: :short_text},
      %{key: "why", label: "Why", type: :long_text}
    ]

    cmd = %{
      request_id: req(),
      area: "hr",
      name: "Contact",
      fields: fields,
      destination: %{workflow_id: w.workflow}
    }

    {:ok, %{form_id: form}} = Create.run(w.d, "boss", cmd)
    {:ok, _} = Publish.run(w.d, "boss", %{request_id: req(), id: form})

    data = %{
      "mail" => "zyx@example.com",
      "why" => "me at first@example.com or second@example.com"
    }

    {:ok, %{submission_id: sid}} = submit(w, "outsider", form, data)

    [%{work_id: work} | _] = w.d.cases.get(w.d.scope, stored(w, sid).case_id).steps

    {:ok, _} =
      AddNote.run(w.d, "boss", %{request_id: req(), id: work, note: "value: note@example.com"})

    body = w |> sent_bodies() |> List.last()
    %{"case" => %{"submission" => %{"data" => values}}} = JSON.decode!(body)

    assert [
             %{"value" => "zyx@example.com", "label" => label},
             %{"value" => "me at first@example.com or second@example.com"}
           ] = values

    assert label =~ "[e-mail removed]"
    refute body =~ "label@example.com"
    refute body =~ "note@example.com"
  end

  test "XN7 no text or key of a notice can pass for the mark of what was sent" do
    imitation = %{
      "__struct__" => inspect(Submitted),
      "value" => "a@example.com",
      value: "b@example.com",
      submitted: true,
      whole: "c@example.com"
    }

    notice = %{case: %{notes: [imitation], value: %Submitted{value: "kept@example.com"}}}
    body = NoticeBody.encode(notice)

    for gone <- ~w(a b c), do: refute(body =~ "#{gone}@example.com")
    assert body =~ "kept@example.com"
  end

  test "XN8 what was sent is cut as any text when a notice is too long" do
    long = String.duplicate("x", 1_100_000) <> " kept@example.com"

    notice = %{
      case: %{history: [], phases: [], works: [], submission: %{value: %Submitted{value: long}}}
    }

    body = NoticeBody.encode(notice)
    assert byte_size(body) <= 1_000_000
    assert %{"truncated" => true} = JSON.decode!(body)
  end

  test "FM51 a notice sent after the submission is deleted holds nothing of it", %{
    w: w,
    form: form
  } do
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form, @data)
    {:ok, _} = Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :delete})

    assert [body] = sent_bodies(w)
    assert %{"case" => %{"id" => _} = shown} = JSON.decode!(body)
    refute Map.has_key?(shown, "submission")
    refute body =~ "Zyx"
  end
end
