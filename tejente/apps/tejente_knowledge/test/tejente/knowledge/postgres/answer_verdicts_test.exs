defmodule Tejente.Knowledge.Postgres.AnswerVerdictsTest do
  @moduledoc "GP11: the verdicts of the answer judge in PostgreSQL, per network, question, claim version and model."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoAnswerVerdicts, as: Verdicts
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()
  setup do: Postgres.empty!()

  test "GP11 a saved verdict is read back by question, claim, version and model" do
    scope = Scope.new("acme")
    assert Verdicts.get(scope, "h", "c1", 1, "m") == nil
    assert :ok = Verdicts.save(scope, "h", "c1", 1, "m", %{score: 0.91, confidence: 0.8})
    assert %{score: 0.91, confidence: 0.8} = Verdicts.get(scope, "h", "c1", 1, "m")

    assert Verdicts.get(scope, "h", "c1", 2, "m") == nil
    assert Verdicts.get(scope, "h", "c1", 1, "other") == nil
    assert Verdicts.get(scope, "other", "c1", 1, "m") == nil
    assert Verdicts.get(scope, "h", "c2", 1, "m") == nil
  end

  test "GP11 saving again replaces the verdict" do
    scope = Scope.new("acme")
    :ok = Verdicts.save(scope, "h", "c1", 1, "m", %{score: 0.2, confidence: 0.2})
    :ok = Verdicts.save(scope, "h", "c1", 1, "m", %{score: 1, confidence: 1})
    assert %{score: 1.0, confidence: 1.0} = Verdicts.get(scope, "h", "c1", 1, "m")
  end

  test "GP11 a verdict of one network is invisible to another (ADR-031)" do
    :ok = Verdicts.save(Scope.new("acme"), "h", "c1", 1, "m", %{score: 0.9, confidence: 0.9})
    assert Verdicts.get(Scope.new("globex"), "h", "c1", 1, "m") == nil
  end
end
