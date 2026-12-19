defmodule Tejente.Knowledge.Shared.Domain.DomainFixturesTest do
  @moduledoc "Pure domain functions against the expected results of `test/fixtures/domain.json`."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.{
    AreaTree,
    DomainError,
    Facts,
    IsoDuration,
    Notices,
    SameQuestion
  }

  alias Tejente.Knowledge.Shared.Domain.{SuspicionCause, TargetKind, TtlPolicy}

  @fixture Path.expand("../../../../fixtures/domain.json", __DIR__)
           |> File.read!()
           |> JSON.decode!()

  defp dt(iso), do: iso |> DateTime.from_iso8601() |> elem(1)
  defp same_instant?(%DateTime{} = a, iso), do: DateTime.compare(a, dt(iso)) == :eq

  test "CL6 adds ISO 8601 durations exactly as the fixtures say, including month overflow" do
    for %{"from" => from, "iso" => iso} = row <- @fixture["add_duration"] do
      case {row, IsoDuration.new(iso)} do
        {%{"result" => expected}, {:ok, d}} ->
          assert same_instant?(IsoDuration.add(dt(from), d), expected), "#{from} + #{iso}"

        {%{"error" => "invalid_duration"}, result} ->
          assert {:error, %DomainError{code: :invalid_duration}} = result, iso
      end
    end
  end

  test "CL6 the default validity follows the shortest tag TTL, then default" do
    for %{"ttl" => ttl, "tags" => tags, "result" => expected} <- @fixture["default_valid_until"] do
      result = TtlPolicy.default_valid_until(%{ttl: ttl}, ~U[2026-01-31 10:00:00.000Z], tags)
      if expected, do: assert(same_instant?(result, expected)), else: assert(result == nil)
    end
  end

  test "IN2 same facts: same figures and negations" do
    for %{"a" => a, "b" => b, "result" => expected} <- @fixture["same_facts"],
        do: assert(Facts.same?(a, b) == expected, "#{a} / #{b}")
  end

  test "GA2 same question: same content words and facts" do
    for %{"a" => a, "b" => b, "result" => expected} <- @fixture["same_question"],
        do: assert(SameQuestion.same?(a, b) == expected, "#{a} / #{b}")
  end

  test "DE5 ids carry their kind as a prefix" do
    for %{"id" => id, "result" => expected} <- @fixture["kind_of"],
        do: assert(TargetKind.kind_of(id) == (expected && String.to_existing_atom(expected)), id)
  end

  test "SE2 describes a suspicion cause" do
    for %{"cause" => c, "result" => expected} <- @fixture["describe_cause"] do
      cause = SuspicionCause.new(c["root"], String.to_existing_atom(c["origin"]), c["ref"])
      assert Notices.describe_cause(cause) == expected
    end
  end

  test "CL5 validates the area tree as the fixtures say" do
    for %{"areas" => areas, "result" => expected} <- @fixture["validate_area_tree"] do
      areas =
        Enum.map(areas, fn a ->
          %{
            id: a["id"],
            parent: a["parent"],
            policy: %{
              default_visibility: a["policy"]["defaultVisibility"],
              forbidden_data: a["policy"]["forbiddenData"]
            }
          }
        end)

      assert AreaTree.validate(areas) ==
               Enum.map(expected, &%{area: &1["area"], message: &1["message"]})
    end
  end
end
