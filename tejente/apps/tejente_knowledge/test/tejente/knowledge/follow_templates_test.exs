defmodule Tejente.Knowledge.FollowTemplatesTest do
  # WF49 (SPRINT-126, ADR-125): the own title and body of a subscription, pure.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Follows.Domain.{Events, Template}

  @all ~w(workflow.name case.name case.id phase phase.previous work.title work.state work.outcome
          assignee actor reason area link date summary)

  test "WF49 every event has its fields from one closed table" do
    assert Enum.sort(Template.fields()) == Enum.sort(@all)

    for %{name: name, fields: fields} <- Events.all() do
      assert fields -- @all == [], name
      assert ~w(workflow.name actor area date) -- fields == [], name
      assert "summary" in fields == (name == "case.finished"), name
      assert "link" in fields == not String.starts_with?(name, "workflow."), name
      assert "work.title" in fields == String.starts_with?(name, "work."), name
      assert "work.outcome" in fields == (name == "work.closed"), name
    end

    assert "assignee" in Events.fetch("case.blocked").fields
    assert "phase.previous" in Events.fetch("case.advanced").fields
    refute "reason" in Events.fetch("case.started").fields
  end

  test "WF49 the fields a text uses and may not are named" do
    fields = Events.fetch("case.blocked").fields

    assert Template.unknown("{{case.name}} at {{ phase }}", fields) == []

    assert Template.unknown("{{nope}} {{summary}} {{}} {{case.name}} {{nope}}", fields) ==
             ["nope", "summary", ""]

    assert Template.unknown("a { b } {{ c", fields) == []
  end

  test "WF49 fields are replaced once, in one pass, and only link is a link" do
    values = %{
      "case.name" => "{{reason}}",
      "reason" => "because",
      "link" => "https://example.test/n/a/cases/1",
      "assignee" => nil
    }

    segments = Template.fill("{{case.name}}|{{assignee}}|{{link}}|{{case.name", values)

    assert Enum.map_join(segments, fn {_, text} -> text end) ==
             "{{reason}}||https://example.test/n/a/cases/1|{{case.name"

    assert [{:link, "https://example.test/n/a/cases/1"}] =
             Enum.filter(segments, &match?({:link, _}, &1))
  end
end
