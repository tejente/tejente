defmodule Tejente.Accounts.LegalTexts.LegalAcceptanceUseCasesTest do
  use ExUnit.Case, async: true

  alias Tejente.Accounts.LegalTexts.Application.{
    AcceptLegalTexts,
    CountAcceptances,
    LastAcceptance,
    PendingAcceptance
  }

  alias Tejente.Accounts.Test.{
    Deps,
    InMemoryAcceptanceRepository,
    InMemoryPublicationRepository,
    Mothers
  }

  alias Tejente.Shared.Actor

  @now ~U[2026-12-25 12:00:00.000000Z]

  defmodule Clock do
    @moduledoc false
    def utc_now, do: ~U[2026-12-25 12:00:00.000000Z]
  end

  defmodule Roles do
    @moduledoc false
    def roles, do: %{"admin" => :all}
  end

  defp deps do
    %{
      repository: InMemoryPublicationRepository,
      acceptances: InMemoryAcceptanceRepository,
      platform_roles: Roles,
      clock: Clock
    }
  end

  defp person(roles \\ []),
    do: Actor.user(Mothers.registered_user(roles, Deps.users()).id, [])

  defp publish(number) do
    :ok =
      InMemoryPublicationRepository.insert(%{
        number: number,
        published_by: "x",
        published_at: nil
      })
  end

  defp accept(actor, number),
    do: AcceptLegalTexts.run(%{actor: actor, number: number, hash: "h", locale: "es"}, deps())

  defp pending(actor), do: PendingAcceptance.run(%{actor: actor}, deps())

  test "LT16 a person accepts the publication in force, with the date of now" do
    actor = person()
    publish(1)
    assert pending(actor) == {:ok, 1}
    assert accept(actor, 1) == :ok
    assert pending(actor) == {:ok, nil}

    assert {:ok, %{number: 1, hash: "h", locale: "es", accepted_at: @now}} =
             LastAcceptance.run(%{actor: actor}, deps())
  end

  test "LT16 one that is no longer in force is refused, and nothing is stored" do
    actor = person()
    publish(1)
    publish(2)

    assert accept(actor, 1) == {:error, {:stale, 2}}
    assert accept(actor, nil) == {:error, {:stale, 2}}
    assert LastAcceptance.run(%{actor: actor}, deps()) == {:ok, nil}
  end

  test "LT16 with nothing published there is nothing to accept" do
    assert accept(person(), nil) == {:error, {:stale, nil}}
  end

  test "LT15 whoever is not a signed-in person is asked nothing and accepts nothing" do
    %{id: owner} = Mothers.registered_user([], Deps.users())
    publish(1)

    for actor <- [Actor.anonymous(), Actor.agent("key", owner, []), Actor.system(), nil] do
      assert pending(actor) == {:ok, nil}
      assert {:error, {:forbidden, _}} = accept(actor, 1)
      assert LastAcceptance.run(%{actor: actor}, deps()) == {:ok, nil}
    end

    assert pending(Actor.user(owner, [])) == {:ok, 1}
    assert pending(person(["admin"])) == {:ok, nil}
  end

  test "LT18 who manages the legal texts reads the totals of the one in force" do
    manager = Actor.user("manager", ["accounts.legal_texts.manage"])
    assert CountAcceptances.run(%{actor: manager}, deps()) == {:ok, nil}

    [one, _two] = [person(), person()]
    person(["admin"])
    publish(1)
    :ok = accept(one, 1)

    assert CountAcceptances.run(%{actor: manager}, deps()) ==
             {:ok, %{number: 1, accepted: 1, pending: 1}}

    assert {:error, {:forbidden, _}} = CountAcceptances.run(%{actor: one}, deps())
  end
end
