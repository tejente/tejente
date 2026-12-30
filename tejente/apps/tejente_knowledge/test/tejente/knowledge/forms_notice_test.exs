defmodule Tejente.Knowledge.FormsNoticeTest do
  @moduledoc "FM51: a system that is told of a case a form opened gets the submission, composed when sent."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormCasesWorld

  alias Tejente.Knowledge.ExternalSystems.Application.Deliver
  alias Tejente.Knowledge.Forms.Application.Mark
  alias Tejente.Knowledge.Test.InMemory.{Env, Sender}

  setup do
    w = world()
    system = system!(w, "hr")

    wf =
      workflow!(w, "hr", phases(), [%{system: system, events: [%{event: "case.started"}]}])

    form = form!(w, wf, %{highlights: ["why"]})
    {:ok, w: w, form: form}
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

    # an e-mail address never leaves in a notice (XN7)
    refute body =~ "zyx@example.com"
    refute kept(w) =~ "Zyx"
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
