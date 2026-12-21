defmodule TejenteWeb.Mcp.InputErrorsTest do
  # A bad call teaches how to make it right (ADR-049): the argument the tool does not have, the one it
  # needs and the value it will not take, said in the terms of the tool, over HTTP.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.Mcp.{Input, Definitions}

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("i"))
    owner = member(network, "ana", :person, ["role:manager"])
    call = fn name, args -> call(port, owner, network, name, args) end
    {:ok, call: call}
  end

  defp rid, do: "request-#{System.unique_integer([:positive])}"

  defp message(%{
         error?: true,
         body: %{"error" => %{"code" => "invalid_input", "message" => text}}
       }),
       do: text

  test "decide says that claimId is not its field and ids is a list", %{call: call} do
    text =
      message(
        call.("decide", %{"requestId" => rid(), "action" => "approve", "claimId" => "claim_x"})
      )

    assert text =~ "claimId is not a field of decide"
    assert text =~ "ids is a list of claim ids"
  end

  test "link says that kind is not its field and type is one of three", %{call: call} do
    text =
      message(
        call.("link", %{
          "requestId" => rid(),
          "from" => "claim_a",
          "to" => "claim_b",
          "kind" => "depends_on"
        })
      )

    assert text =~ "kind is not a field of link"
    assert text =~ "depends_on, uses or applies"
  end

  test "link without type says what type is", %{call: call} do
    text = message(call.("link", %{"requestId" => rid(), "from" => "claim_a", "to" => "claim_b"}))

    assert text =~ "link needs type"
    assert text =~ "depends_on, uses or applies"
  end

  test "list_claims sends a state it does not have to explore to_review", %{call: call} do
    text = message(call.("list_claims", %{"states" => ["proposed"]}))

    assert text =~ ~s(states has "proposed")
    assert text =~ "Allowed: active, suspect, disputed, expired, historical, archived"
    assert text =~ "explore mode to_review"
  end

  test "what it accepts still passes", %{call: call} do
    assert %{error?: false, body: %{"claims" => []}} =
             call.("list_claims", %{"states" => ["active"], "area" => "projects"})
  end

  test "a batch with nothing to decide is not a success", %{call: call} do
    text = message(call.("decide", %{"requestId" => rid(), "action" => "approve", "ids" => []}))

    assert text =~ "decide needs ids"
    assert text =~ "a list"
  end

  test "an argument no tool has names the tool's fields" do
    for tool <- Definitions.tools() do
      assert {:error, text} = Input.check(tool, %{"zzz" => 1})
      assert text =~ ~s(unknown argument "zzz")
      assert text =~ to_string(tool)
    end
  end

  test "every tool that needs a field says which ones it needs" do
    for tool <- Definitions.tools(), field <- required(tool), reduce: 0 do
      count ->
        assert {:error, text} = Input.check(tool, %{})
        assert text =~ field
        count + 1
    end
  end

  defp required(tool) do
    schema = Definitions.input(tool)

    fields =
      (schema[:required] || []) ++
        Enum.flat_map(schema[:anyOf] || [], fn branch -> branch[:required] || [] end)

    Enum.map(fields, &to_string/1)
  end
end
