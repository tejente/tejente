defmodule TejenteWeb.CompositionTest do
  @moduledoc "ADR-048: the composition root puts the member and the API key in the scope's caller."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.{NetworkConfig, Scope}
  alias Tejente.Shared.Actor
  alias TejenteWeb.Composition

  test "an agent carries its API key as the meter of its calls" do
    member = %{actor: %{id: "ana"}}
    actor = %{Actor.agent("key_1", "user_1", [], "estudio") | label: "mcp-ana"}

    assert Composition.caller(member, actor) == %{
             actor: "ana",
             api_key_id: "key_1",
             api_key_name: "mcp-ana"
           }
  end

  test "a person carries only the member" do
    assert Composition.caller(%{actor: %{id: "ana"}}, Actor.user("user_1", [])) == %{actor: "ana"}
  end

  test "the deps keep the caller in the scope" do
    d = Composition.deps("estudio", %NetworkConfig{}, caller: %{actor: "ana"})

    assert d.scope.caller == %{actor: "ana"}
    assert Scope.caller(d.scope) == %{actor: "ana"}
    assert Scope.caller(nil) == %{}
  end
end
