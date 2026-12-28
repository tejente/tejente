defmodule Tejente.Knowledge.OnboardingRuleTest do
  @moduledoc "OG3–OG5 (ADR-130): what is offered to whom, without reading anything."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Onboarding.Domain.Rule

  @now ~U[2027-03-31 12:00:00Z]

  defp ago(days, seconds \\ 0), do: DateTime.add(@now, -(days * 86_400 + seconds), :second)

  defp subject(fields) do
    Map.merge(
      %{admin?: false, kind: :person, joined_at: nil, network_created_at: nil, now: @now},
      Map.new(fields)
    )
  end

  defp admin(days, extra \\ 0),
    do: subject(admin?: true, network_created_at: ago(days, extra))

  defp member(days, extra \\ 0), do: subject(joined_at: ago(days, extra))

  test "OG3 where the network is goes by how many people got an answer" do
    assert Rule.stage(0) == :first_answer
    assert Rule.stage(1) == :second_person
    assert Rule.stage(2) == :done
    assert Rule.stage(7) == :done
  end

  test "OG4 an administrator is offered the result while the network is at most 30 days old" do
    assert Rule.offer(admin(0), nil) == :result
    assert Rule.offer(admin(30), nil) == :result
    assert Rule.offer(admin(30, 1), nil) == :none
    assert Rule.offer(subject(admin?: true), nil) == :none
  end

  test "OG4 reading the guide does not stop the administrator; declining does" do
    assert Rule.offer(admin(1), %{read_at: @now, declined_at: nil}) == :result
    assert Rule.offer(admin(1), %{read_at: nil, declined_at: @now}) == :none
  end

  test "OG5 whoever joined at most 14 days ago is offered the orientation, whatever the network's age" do
    assert Rule.offer(member(0), nil) == :orientation
    assert Rule.offer(member(14), nil) == :orientation
    assert Rule.offer(member(14, 1), nil) == :none
    assert Rule.offer(%{member(1) | network_created_at: ago(900)}, nil) == :orientation
    assert Rule.offer(subject([]), nil) == :none
  end

  test "OG5 reading or declining stops the orientation" do
    assert Rule.offer(member(1), %{read_at: @now, declined_at: nil}) == :none
    assert Rule.offer(member(1), %{read_at: nil, declined_at: @now}) == :none
  end

  test "OG5 a member of kind agent is offered nothing" do
    assert Rule.offer(%{member(1) | kind: :agent}, nil) == :none
    assert Rule.offer(%{admin(1) | kind: :agent}, nil) == :none
  end

  test "OG4 an administrator is never offered the orientation" do
    assert Rule.offer(%{admin(31) | joined_at: ago(1)}, nil) == :none
  end
end
