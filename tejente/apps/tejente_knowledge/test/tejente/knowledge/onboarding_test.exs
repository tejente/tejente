defmodule Tejente.Knowledge.OnboardingTest do
  @moduledoc "OG1–OG9 (ADR-130): the guide, the no and what `whoami` finds out, over a fixed clock."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.History.Application.History
  alias Tejente.Knowledge.Onboarding.Application.{Decline, Discover, Guide, Guides}
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @now ~U[2027-03-31 12:00:00Z]

  defp ago(days, seconds \\ 0), do: DateTime.add(@now, -(days * 86_400 + seconds), :second)

  defp world(opts \\ []) do
    money = %Area{
      id: "money",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    actors =
      Fixture.actors() ++ [%{id: "boss", kind: :person, roles: [], admin: true}]

    Fixture.setup([areas: Fixture.areas() ++ [money], actors: actors, now: @now] ++ opts)
  end

  @open "Porch repainting happens each spring, handled by our site crew."
  @hidden "Partners distribute yearly bonuses during January."

  # both areas are open: what the partner proposes is published
  defp publish(w, area, text) do
    {:ok, %{status: :published, claim_id: id}} =
      Propose.run(w.d, "marta", Fixture.cmd(area: area, text: text))

    id
  end

  defp ask(w, who, question) do
    {:ok, found} = Search.run(w.d, who, %{question: question})
    found
  end

  defp discover(w, who, dates) do
    {:ok, found} = Discover.run(w.d, who, dates)
    found
  end

  defp boss(w, created \\ ago(1)),
    do: discover(w, "boss", %{network_created_at: created, joined_at: ago(100)})

  defp member(w, joined, who \\ "pedro"),
    do: discover(w, who, %{network_created_at: ago(900), joined_at: joined})

  defp guide(w, who) do
    {:ok, guide} = Guide.run(w.d, who)
    guide
  end

  defp decline(w, who), do: Decline.run(w.d, who)

  defp choice(w, who), do: w.d.onboarding.get(w.d.scope, who)

  test "OG10 the two guides match their fixtures byte for byte" do
    assert Guides.roles() == [:administrator, :member]

    for role <- Guides.roles() do
      path = Path.expand("../../fixtures/onboarding/#{role}.md", __DIR__)
      assert Guides.text(role) == File.read!(path), "the guide of the #{role} changed"
    end
  end

  test "OG1 the guide of an administrator and that of a member, with where they are" do
    w = world()

    assert guide(w, "boss") == %{
             role: "administrator",
             next: :first_answer,
             guide: Guides.text(:administrator)
           }

    assert guide(w, "pedro") == %{
             role: "member",
             next: :first_answer,
             guide: Guides.text(:member)
           }
  end

  test "OG1 the guide records that this person read it, once" do
    w = world()
    guide(w, "pedro")
    Env.update(w.env, &%{&1 | clock: DateTime.add(@now, 1, :day)})
    guide(w, "pedro")

    assert %{read_at: @now, declined_at: nil} = choice(w, "pedro")
    assert choice(w, "boss") == nil
  end

  test "OG1 the guide works after a no, past the windows and in an old network" do
    w = world()
    {:ok, _} = decline(w, "pedro")

    assert %{guide: "# How to use this network" <> _} = guide(w, "pedro")
    assert %{declined_at: @now, read_at: @now} = choice(w, "pedro")
    # asking does not undo the no
    assert member(w, ago(1)) == nil
  end

  test "OG2 declining is kept once and repeating it changes nothing" do
    w = world()
    assert decline(w, "boss") == {:ok, %{declined: true}}
    Env.update(w.env, &%{&1 | clock: DateTime.add(@now, 1, :day)})
    assert decline(w, "boss") == {:ok, %{declined: true}}

    assert %{declined_at: @now} = choice(w, "boss")
    assert boss(w) == nil
  end

  test "OG3 an answered search of one person gives second_person; of two, nothing more" do
    w = world()
    publish(w, "projects", @open)
    assert %{next: :first_answer} = boss(w)

    assert %{answered: true} = ask(w, "boss", @open)
    assert %{next: :second_person} = boss(w)
    # the same person again is still one person
    ask(w, "boss", @open)
    assert %{next: :second_person} = boss(w)

    ask(w, "pedro", @open)
    assert boss(w) == nil
    assert %{next: :done} = guide(w, "boss")
  end

  test "OG3 a search that is not answered reaches nothing" do
    w = world()
    publish(w, "projects", @open)

    assert %{answered: false} = ask(w, "pedro", "Zeppelins fly above the bakery at midnight?")
    assert %{next: :first_answer} = boss(w)
  end

  test "OG3 an audit entry reaches nothing" do
    w = world()
    id = publish(w, "projects", @open)
    {:ok, _} = History.run(w.d, "eva", %{id: id, include_queries: true})

    # even one that says what answered it
    Env.update_net(w.d.scope, fn net ->
      %{net | usage: Enum.map(net.usage, &Map.put(&1, :answered_by, [id]))}
    end)

    assert [%{kind: :audit, answered: true, result_ids: [^id]}] = w.d.usage.list(w.d.scope, %{})
    assert %{next: :first_answer} = boss(w)
  end

  test "OG7 an answered search about a claim the caller cannot read changes nothing for it" do
    w = world()
    publish(w, "projects", @open)
    publish(w, "money", @hidden)

    assert %{answered: true} = ask(w, "marta", @hidden)

    assert %{next: :first_answer} = boss(w)
    assert %{next: :first_answer} = guide(w, "boss")
    # who may read it, counts it
    assert %{next: :second_person} = guide(w, "marta")
  end

  test "OG7 a readable claim found beside the hidden answer does not count it" do
    w = world()
    publish(w, "money", @hidden)
    other = publish(w, "projects", @open)

    %{results: results} = ask(w, "marta", @hidden)
    assert other in Enum.map(results, & &1.id)
    assert %{next: :first_answer} = guide(w, "boss")
  end

  test "OG3 OG7 an answered search that does not say what answered it counts for nothing" do
    w = world()

    disputed =
      publish(
        w,
        "projects",
        "Partners distribute yearly bonuses among the porch crew in January."
      )

    publish(w, "money", @hidden)

    Env.update_db(w.d.scope, fn db ->
      claim = OMap.get(db.claims, disputed)
      %{db | claims: OMap.put(db.claims, disputed, %{claim | state: :disputed})}
    end)

    assert %{answered: true} = ask(w, "marta", @hidden)

    # as recorded before a search said what answered it: the hidden claim did, the readable one is as near
    Env.update_net(w.d.scope, fn net ->
      %{net | usage: Enum.map(net.usage, &Map.delete(&1, :answered_by))}
    end)

    assert [%{answered: true, candidates: near}] = w.d.usage.list(w.d.scope, %{})
    assert %{score: score} = Enum.find(near, &(&1.id == disputed))
    assert score >= w.d.config.answer_threshold

    assert %{next: :first_answer} = guide(w, "boss")
    assert %{next: :first_answer} = guide(w, "marta")
  end

  test "OG4 at 30 days the administrator is offered and past them is not" do
    w = world()
    assert %{next: :first_answer, instruction: instruction} = boss(w, ago(30))
    assert instruction =~ "action decline"
    assert boss(w, ago(30, 1)) == nil
    assert boss(w, nil) == nil
  end

  test "OG5 at 14 days a member is offered the orientation and past them is not" do
    w = world()
    assert %{next: :orientation} = member(w, ago(14))
    assert member(w, ago(14, 1)) == nil
    assert member(w, nil) == nil

    guide(w, "pedro")
    assert member(w, ago(1)) == nil
    assert %{next: :orientation} = member(w, ago(1), "ana")
  end

  test "OG6 the instruction says to offer it once, in their language, and how to say no" do
    w = world()

    for %{instruction: instruction} <- [boss(w), member(w, ago(1))] do
      assert instruction =~ "once"
      assert instruction =~ "language"
      assert instruction =~ "action decline"
      assert instruction =~ "before the network skill"
      assert length(String.split(instruction, ". ")) <= 2
    end
  end

  test "OG9 a suspended network gives the guide without recording and refuses the no" do
    w = world()
    Env.update_net(w.d.scope, &%{&1 | status: :suspended})

    assert %{guide: _} = guide(w, "pedro")
    assert choice(w, "pedro") == nil
    assert {:error, %{code: :network_suspended}} = decline(w, "pedro")
    assert member(w, ago(1)) == nil
    assert boss(w) == nil
  end

  test "OG9 a deleted network answers nothing" do
    w = world()
    Env.update_net(w.d.scope, &%{&1 | status: :deleted})

    assert {:error, %{code: :not_found}} = Guide.run(w.d, "pedro")
    assert {:error, %{code: :not_found}} = decline(w, "pedro")
    assert {:error, %{code: :not_found}} = Discover.run(w.d, "pedro", %{joined_at: ago(1)})
  end
end
