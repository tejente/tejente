defmodule Tejente.Knowledge.FormsDomainTest do
  @moduledoc "Forms of an area (FM, SPRINT-165): fields, versions, states and the check of a submission. Pure."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Forms.Domain.{Field, Form, Submission, Values}

  @at ~U[2026-12-30 10:00:00Z]

  defp field(key, type, extra \\ %{}),
    do: Map.merge(%{key: key, label: String.upcase(key), type: type}, extra)

  defp fields!(raw) do
    {:ok, fields} = Field.validate(raw)
    fields
  end

  defp all_types do
    fields!([
      field("short", :short_text),
      field("long", :long_text),
      field("amount", :number),
      field("day", :date),
      field("ok", :yes_no),
      field("pick", :option, %{options: ["a", "b"]}),
      field("mail", :email),
      field("tel", :phone)
    ])
  end

  test "FM1 a form has from 1 to 30 fields with their own keys" do
    assert {:error, %{code: :invalid_input}} = Field.validate([])
    assert {:error, %{code: :invalid_input}} = Field.validate(nil)

    many = for n <- 1..31, do: field("f#{n}", :short_text)
    assert {:error, %{message: message}} = Field.validate(many)
    assert message =~ "30"
    assert {:ok, _} = Field.validate(Enum.take(many, 30))

    assert {:error, %{message: message}} =
             Field.validate([field("a", :date), field("a", :number)])

    assert message =~ "\"a\""

    for bad <- [
          field("Bad Key", :date),
          field("a", :colour),
          %{key: "a", type: :date},
          field("a", :option),
          field("a", :option, %{options: []}),
          field("a", :option, %{options: ["x", "x"]}),
          field("a", :date, %{options: ["x"]}),
          field("a", :date, %{label: String.duplicate("x", 201)})
        ] do
      assert {:error, %{code: :invalid_input}} = Field.validate([bad]), inspect(bad)
    end
  end

  test "FM2 each type takes what is valid and keeps it as sent" do
    data = %{
      "short" => " Ana ",
      "long" => "one\ntwo",
      "amount" => 12.5,
      "day" => "2027-02-28",
      "ok" => false,
      "pick" => "b",
      "mail" => "ana@example.com",
      "tel" => "+34 600 100 200"
    }

    assert Values.check(all_types(), data) == {:ok, %{data | "short" => "Ana"}}
  end

  test "FM2 each type refuses what is not valid, naming the field and not the value" do
    for {key, value} <- [
          {"short", 5},
          {"short", String.duplicate("z", 201)},
          {"long", String.duplicate("z", 5001)},
          {"long", "a" <> <<0>>},
          {"amount", "12"},
          {"day", "2027-02-30"},
          {"day", "tomorrow"},
          {"ok", "yes"},
          {"pick", "zzz"},
          {"mail", "not-a-mail"},
          {"tel", "call me"},
          {"tel", "12"}
        ] do
      assert {:error, %{code: :invalid_input, message: message}} =
               Values.check(all_types(), %{key => value}),
             "#{key} #{inspect(value)}"

      assert message =~ "\"#{key}\""
      if is_binary(value), do: refute(message =~ value)
    end
  end

  test "FM2 limits are counted in characters and nothing is cut" do
    fields = fields!([field("short", :short_text), field("long", :long_text)])
    data = %{"short" => String.duplicate("ñ", 200), "long" => String.duplicate("ñ", 5000)}
    assert Values.check(fields, data) == {:ok, data}
  end

  test "FM3 a required field that is missing or empty is refused, an empty optional one is left out" do
    fields = fields!([field("name", :short_text, %{required: true}), field("note", :long_text)])

    for data <- [%{}, %{"name" => ""}, %{"name" => "   "}, %{"name" => nil}] do
      assert {:error, %{message: message}} = Values.check(fields, data)
      assert message =~ "\"name\""
    end

    assert Values.check(fields, %{"name" => "Ana", "note" => ""}) == {:ok, %{"name" => "Ana"}}
  end

  test "FM3 a field the form does not have is refused without being repeated" do
    fields = fields!([field("name", :short_text)])

    assert {:error, %{message: message}} = Values.check(fields, %{"secretvalue" => 1})
    assert message =~ "name"
    refute message =~ "secretvalue"

    for bad <- [nil, "x", [1]] do
      assert {:error, %{code: :invalid_input}} = Values.check(fields, bad)
    end
  end

  test "FM4 a submission of more than 64 KB is refused naming the largest field" do
    fields = fields!(for n <- 1..4, do: field("f#{n}", :long_text))
    data = Map.new(1..4, &{"f#{&1}", String.duplicate("😀", 4100 + &1)})

    assert {:error, %{message: message}} = Values.check(fields, data)
    assert message =~ "64 KB"
    assert message =~ "\"f4\""
  end

  test "FM5 a form goes from draft to published, paused and archived" do
    form = Form.new(%{id: "form_1", area: "sales", by: "ana", at: @at, name: "N"})
    assert form.state == :draft

    assert {form.visibility, form.daily_limit, form.draft, form.version} ==
             {:inherit, 100, 1, nil}

    assert {:error, %{code: :invalid_transition}} = Form.pause(form, @at)
    assert {:ok, published} = Form.publish(form, "boss", @at)
    assert {published.state, published.version, published.draft} == {:published, 1, nil}
    assert {:error, %{code: :invalid_transition}} = Form.publish(published, "boss", @at)

    assert {:ok, paused} = Form.pause(published, @at)
    assert {:ok, %{state: :published, version: 1}} = Form.publish(paused, "boss", @at)

    assert {:ok, archived} = Form.archive(paused, "boss", @at)
    assert archived.state == :archived
    assert {:error, %{code: :invalid_transition}} = Form.publish(archived, "boss", @at)
    assert {:error, %{code: :invalid_transition}} = Form.archive(archived, "boss", @at)
  end

  test "FM5 the daily limit goes from 1 to 10000 and the visibility is one of three" do
    form = Form.new(%{id: "form_1", area: "sales", by: "ana", at: @at, name: "N"})

    assert {:ok, %{daily_limit: 10_000, visibility: :hidden}} =
             Form.settings(form, %{daily_limit: 10_000, visibility: "hidden"}, @at)

    for bad <- [%{daily_limit: 0}, %{daily_limit: 10_001}, %{visibility: "secret"}] do
      assert {:error, %{code: :invalid_input}} = Form.settings(form, bad, @at)
    end
  end

  test "FM8 a submission is processed, marked as spam or deleted, and deleting removes its data" do
    s =
      Submission.new(%{
        id: "submission_1",
        form_id: "form_1",
        version: 1,
        area: "sales",
        origin: :agent,
        by: "ana",
        at: @at,
        data: %{"name" => "Ana"}
      })

    assert s.state == :received
    assert {:ok, processed} = Submission.process(s, "boss", @at)
    assert {processed.state, processed.processed_by} == {:processed, "boss"}
    assert {:error, %{code: :invalid_transition}} = Submission.process(processed, "boss", @at)

    assert {:ok, spam} = Submission.spam(processed, "boss", @at)
    assert {spam.state, spam.spam_at, spam.data} == {:spam, @at, %{"name" => "Ana"}}
    assert Submission.purge(spam).data == nil

    assert {:ok, deleted} = Submission.delete(spam, "boss", @at)
    assert {deleted.state, deleted.deleted_by, deleted.data} == {:deleted, "boss", nil}
    assert {:error, %{code: :invalid_transition}} = Submission.delete(deleted, "boss", @at)
    assert {:error, %{code: :invalid_transition}} = Submission.spam(deleted, "boss", @at)
  end
end
