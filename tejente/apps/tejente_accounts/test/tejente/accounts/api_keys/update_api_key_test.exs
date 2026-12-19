defmodule Tejente.Accounts.ApiKeys.UpdateApiKeyTest do
  # AU9..AU12 (ADR-045): the owner edits a key; its token stays.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, ListAgents, UpdateApiKey}
  alias Tejente.Accounts.ApiKeys.Domain.ApiKeyId
  alias Tejente.Accounts.Test.{Deps, InMemoryApiKeyRepository}
  alias Tejente.Shared.Actor

  @owner "11111111-1111-4111-8111-111111111111"
  @other "22222222-2222-4222-8222-222222222222"
  @held ~w(knowledge.claim.read knowledge.document.read)

  defp actor(id \\ @owner), do: Actor.user(id, @held)

  defp key(deps, name) do
    id = Ecto.UUID.generate()

    {:ok, _} =
      CreateApiKey.run(
        %{
          id: id,
          name: name,
          permissions: ["knowledge.claim.read"],
          network: "n",
          actor: actor()
        },
        deps
      )

    id
  end

  defp stored(id), do: InMemoryApiKeyRepository.search(ApiKeyId.new!(id))

  test "AU9 the owner adds a permission and the secret stays" do
    deps = Deps.api_keys()
    id = key(deps, "muse")
    before = stored(id)

    assert :ok = UpdateApiKey.run(%{actor: actor(), id: id, permissions: @held}, deps)
    assert stored(id).permissions == Enum.sort(@held)
    assert stored(id).secret_hash == before.secret_hash
  end

  test "AU10 no agent, no other person, no permission beyond the owner's" do
    deps = Deps.api_keys()
    id = key(deps, "muse")
    agent = Actor.agent(id, @owner, @held, "n")

    assert {:error, {:forbidden, _}} = UpdateApiKey.run(%{actor: agent, id: id, name: "x"}, deps)

    assert {:error, {:not_owner, _, _}} =
             UpdateApiKey.run(%{actor: actor(@other), id: id, name: "x"}, deps)

    assert {:error, {:permissions_not_held, ["knowledge.claim.decide"]}} =
             UpdateApiKey.run(
               %{actor: actor(), id: id, permissions: ["knowledge.claim.decide"]},
               deps
             )
  end

  test "AU12 a key may be offered from its creation, with a name of its own" do
    deps = Deps.api_keys()

    create = fn name, offered ->
      CreateApiKey.run(
        %{
          id: Ecto.UUID.generate(),
          name: name,
          permissions: ["knowledge.claim.read"],
          network: "n",
          actor: actor(),
          available_for_handoffs: offered
        },
        deps
      )
    end

    {:ok, %{id: id}} = create.("muse", true)
    assert stored(id).available_for_handoffs
    assert {:error, {:agent_name_taken, "Muse"}} = create.("Muse", true)
    assert {:ok, %{id: other}} = create.("Muse", false)
    refute stored(other).available_for_handoffs
  end

  test "AU12 only marked keys are offered, with names that tell them apart" do
    deps = Deps.api_keys()
    muse = key(deps, "muse")
    twin = key(deps, "Muse")
    input = %{actor: Actor.system(), network: "n", user_ids: [@owner]}

    assert {:ok, agents} = ListAgents.run(input, deps)
    assert agents == %{}

    :ok = UpdateApiKey.run(%{actor: actor(), id: muse, available_for_handoffs: true}, deps)
    assert {:ok, %{@owner => [%{name: "muse"}]}} = ListAgents.run(input, deps)

    assert {:error, {:agent_name_taken, _}} =
             UpdateApiKey.run(%{actor: actor(), id: twin, available_for_handoffs: true}, deps)
  end
end
