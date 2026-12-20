defmodule Tejente.Knowledge.PointersTest do
  @moduledoc """
  PT1–PT14 (plan 2026-12-17-pointers, ADR-061): pointers are proposed by whoever writes, approved by the owner of the
  area with `decide`, and their instructions are versioned and re-approved, in a world the test creates.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Pointers.Application.{Get, Propose, Revise, Search, Update}
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Skills.Application.{Archive, Publish}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  # The fixture studio plus an area only partners see (marta owns both `projects` and `secret`), and a policy in
  # `building-solutions` that refuses what looks like a secret.
  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    guarded = %Area{
      id: "guarded",
      owner: "role:partner",
      policy:
        Fixture.policy(
          level: :open,
          forbidden_data: ["email", "(?i)(password|token)\\s*[:=]\\s*\\S+"]
        )
    }

    w = Fixture.setup(areas: Fixture.areas() ++ [secret, guarded])

    for {area, name, kind} <- [
          {"projects", "sistema", :system},
          {"projects", "persona", :person},
          {"projects", "documento", :document},
          {"projects", "cliente", :generic},
          {"secret", "sistema", :system},
          {"guarded", "sistema", :system}
        ] do
      {:ok, _} =
        DeclareType.run(w.d, "marta", %{
          request_id: req(),
          area: area,
          name: name,
          kind: kind
        })
    end

    Map.merge(w, %{
      erp: entity!(w, %{type: "sistema", name: "ERP"}),
      member:
        entity!(w, %{type: "persona", name: "Laura", person_kind: :member, member_id: "pedro"}),
      external: entity!(w, %{type: "persona", name: "Gestor", person_kind: :external}),
      doc: entity!(w, %{type: "documento", name: "Plano", document_kind: :external}),
      client: entity!(w, %{type: "cliente", name: "Benimaclet"}),
      hidden: entity!(w, %{area: "secret", type: "sistema", name: "Caja negra"}),
      guarded_system: entity!(w, %{area: "guarded", type: "sistema", name: "Caja"})
    })
  end

  defp entity!(w, fields) do
    {:ok, %{entity_id: id}} =
      Create.run(
        w.d,
        "marta",
        Map.merge(%{request_id: req(), area: "projects"}, Map.new(fields))
      )

    id
  end

  @system %{mcp: %{name: "erp-mcp", source: "internal catalog"}, tool: "get_client"}

  defp propose(w, actor, fields \\ %{}) do
    Propose.run(
      w.d,
      actor,
      Map.merge(
        %{
          request_id: req(),
          area: "projects",
          name: "ERP clients",
          description: "Billing data of the clients",
          destination: w.erp
        }
        |> Map.merge(@system),
        Map.new(fields)
      )
    )
  end

  # a command with its own fields and nothing of @system, with a new request id on every call
  defp raw(w, actor, base, fields),
    do: Propose.run(w.d, actor, base |> Map.merge(Map.new(fields)) |> Map.put(:request_id, req()))

  defp propose!(w, actor, fields \\ %{}) do
    {:ok, r} = propose(w, actor, fields)
    r
  end

  defp decide(w, actor, ids, action, extra \\ %{}) do
    {:ok, %{results: results}} =
      Decide.run(w.d, actor, Map.merge(%{request_id: req(), ids: ids, action: action}, extra))

    results
  end

  defp approve!(w, actor, id), do: assert([%{ok: true}] = decide(w, actor, [id], :approve))

  # a pointer to the ERP that is active, proposed by pedro and approved by marta
  defp active!(w, fields \\ %{}) do
    r = propose!(w, "pedro", fields)
    approve!(w, "marta", r.pointer_id)
    r
  end

  defp get(w, actor, id), do: Get.run(w.d, actor, %{id: id})

  defp get!(w, actor, id) do
    {:ok, p} = get(w, actor, id)
    p
  end

  defp search(w, actor, cmd \\ %{}) do
    {:ok, r} = Search.run(w.d, actor, cmd)
    r
  end

  defp revise(w, actor, id, fields),
    do: Revise.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, Map.new(fields)))

  defp revise!(w, actor, id, fields) do
    {:ok, r} = revise(w, actor, id, fields)
    r
  end

  defp update(w, actor, id, fields),
    do: Update.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, Map.new(fields)))

  defp db(w), do: Env.db(w.d.scope)

  describe "proposing and approving (PT1, PT2)" do
    test "PT1 whoever writes in the area proposes a pointer to a system: it is proposed, with its revision pending" do
      w = world()

      assert {:ok, %{state: :proposed, area: "projects", name: "ERP clients"} = r} =
               propose(w, "pedro")

      assert String.starts_with?(r.pointer_id, "pointer_")
      assert String.starts_with?(r.revision_id, "ptrr_")

      assert %{
               state: :proposed,
               owner: "role:partner",
               destination: id,
               pending: %{state: :pending, tool: "get_client"}
             } = pointer = get!(w, "pedro", r.pointer_id)

      assert id == w.erp
      refute Map.has_key?(pointer, :current)
    end

    test "PT1 it does not exist for anybody else, not even in search, until the owner approves it" do
      w = world()
      r = propose!(w, "pedro")

      for actor <- ["ana", "luis", "rosa"] do
        assert {:error, %{code: :not_found}} = get(w, actor, r.pointer_id)
        assert %{pointers: [], total: 0} = search(w, actor)
      end

      # its author and who can approve see it
      for actor <- ["pedro", "marta"] do
        assert {:ok, %{state: :proposed}} = get(w, actor, r.pointer_id)
        assert %{pointers: [%{id: id, state: :proposed}], total: 1} = search(w, actor)
        assert id == r.pointer_id
      end

      approve!(w, "marta", r.pointer_id)

      assert %{state: :active, current: %{state: :approved, tool: "get_client"}} =
               pointer = get!(w, "ana", r.pointer_id)

      refute Map.has_key?(pointer, :pending)
      assert %{pointers: [%{id: id, state: :active}]} = search(w, "ana")
      assert id == r.pointer_id
    end

    test "PT2 approving makes the pointer active and its first revision approved, and tells who proposed it" do
      w = world()
      r = propose!(w, "pedro")

      assert [%{ok: true, effects: [effect]}] = decide(w, "marta", [r.pointer_id], :approve)
      assert effect =~ "approved"

      assert %{state: :active, decided_by: "marta", history: history} =
               get!(w, "marta", r.pointer_id)

      assert [:proposed, :approved] = Enum.map(history, & &1.kind)
      assert %{state: :approved, decided_by: "marta"} = get!(w, "marta", r.pointer_id).current

      assert Enum.any?(db(w).outbox, &(&1.recipient == "pedro" and &1.summary =~ "approved"))
    end

    test "PT2 rejecting needs a reason and leaves it rejected, with the reason, for its author to read" do
      w = world()
      r = propose!(w, "pedro")

      assert [%{ok: false, error: %{code: :reason_required}}] =
               decide(w, "marta", [r.pointer_id], :reject)

      assert [%{ok: true}] =
               decide(w, "marta", [r.pointer_id], :reject, %{reason: "We use another ERP"})

      assert %{state: :rejected, reason: "We use another ERP"} =
               pointer = get!(w, "pedro", r.pointer_id)

      refute Map.has_key?(pointer, :pending)
      refute Map.has_key?(pointer, :current)
      assert {:error, %{code: :not_found}} = get(w, "ana", r.pointer_id)
      assert %{pointers: [], total: 0} = search(w, "ana")

      assert [%{ok: false, error: %{code: :invalid_transition}}] =
               decide(w, "marta", [r.pointer_id], :approve)
    end

    test "PT2 whoever is not the owner cannot approve: the author is refused, and who does not see it finds nothing" do
      w = world()
      r = propose!(w, "pedro")

      assert [%{ok: false, error: %{code: :forbidden}}] =
               decide(w, "pedro", [r.pointer_id], :approve)

      assert [%{ok: false, error: %{code: :forbidden}}] =
               decide(w, "pedro", [r.pointer_id], :reject, %{reason: "x"})

      assert [%{ok: false, error: %{code: :not_found}}] =
               decide(w, "ana", [r.pointer_id], :approve)

      assert %{state: :proposed} = get!(w, "marta", r.pointer_id)
    end

    test "PT13 pointers are decided one by one: a batch approval is refused and nothing is approved" do
      w = world()
      one = propose!(w, "pedro")
      two = propose!(w, "pedro", %{name: "ERP invoices"})

      assert {:error, %{code: :invalid_input, message: message}} =
               Decide.run(w.d, "marta", %{
                 request_id: req(),
                 ids: [one.pointer_id, two.pointer_id],
                 action: :approve
               })

      assert message =~ "one by one"
      assert %{state: :proposed} = get!(w, "marta", one.pointer_id)
      assert %{state: :proposed} = get!(w, "marta", two.pointer_id)
    end

    test "PT2 decide on a pointer takes only approve and reject" do
      w = world()
      r = propose!(w, "pedro")

      assert [%{ok: false, error: %{code: :invalid_action}}] =
               decide(w, "marta", [r.pointer_id], :archive, %{reason: "x"})
    end

    test "PT1 the area must be seen, the network writable, and the destination an entity that exists" do
      w = world()
      assert {:error, %{code: :area_not_found}} = propose(w, "pedro", %{area: "nowhere"})
      assert {:error, %{code: :not_found}} = propose(w, "pedro", %{destination: "entity_nope"})
      assert {:error, %{code: :invalid_input}} = propose(w, "pedro", %{name: ""})
      assert {:error, %{code: :invalid_input}} = propose(w, "pedro", %{description: nil})
    end
  end

  describe "the instructions by kind of destination (PT6)" do
    @base %{area: "projects", name: "P", description: "What lives there"}

    test "PT6 a system without tool, or without mcp, is refused" do
      w = world()

      assert {:error, %{code: :invalid_input, message: message}} =
               propose(w, "pedro", %{tool: nil})

      assert message =~ "tool"

      assert {:error, %{message: message}} = propose(w, "pedro", %{mcp: nil})
      assert message =~ "mcp"

      assert {:error, %{message: message}} = propose(w, "pedro", %{mcp: nil, tool: nil})
      assert message =~ "mcp and tool"
    end

    test "PT6 a member person needs no instructions at all" do
      w = world()

      assert {:ok, %{state: :proposed}} = raw(w, "pedro", @base, %{destination: w.member})
    end

    test "PT6 an external person needs contact and a skill or a procedure" do
      w = world()

      assert {:error, %{message: message}} =
               raw(w, "pedro", @base, %{destination: w.external, procedure: "Mail them"})

      assert message =~ "contact"

      assert {:error, %{message: message}} =
               raw(w, "pedro", @base, %{destination: w.external, contact: "g@x.es"})

      assert message =~ "skill or procedure"

      assert {:ok, _} =
               raw(w, "pedro", @base, %{
                 destination: w.external,
                 contact: "g@x.es",
                 procedure: "Mail them"
               })
    end

    test "PT6 an external document needs a skill or procedure and a generic entity a procedure" do
      w = world()

      assert {:error, %{message: message}} = raw(w, "pedro", @base, %{destination: w.doc})
      assert message =~ "skill or procedure"

      assert {:ok, _} =
               raw(w, "pedro", @base, %{destination: w.doc, procedure: "Open the drive"})

      assert {:error, %{message: message}} =
               raw(w, "pedro", @base, %{destination: w.client, tool: "x"})

      assert message =~ "procedure"

      assert {:ok, _} =
               raw(w, "pedro", @base, %{destination: w.client, procedure: "Ask finance"})
    end
  end

  describe "the reference to a skill (PT7)" do
    defp publish_skill!(w, actor, area, name) do
      {:ok, _} =
        Publish.run(w.d, actor, %{
          request_id: req(),
          area: area,
          name: name,
          version: "1.0.0",
          file: %{content: "PK-zip", name: "s.zip", media_type: "application/zip"},
          confirm: true
        })
    end

    defp by_skill(w, actor, skill) do
      propose(w, actor, %{
        name: "Gestor",
        destination: w.external,
        contact: "g@x.es",
        skill: skill,
        mcp: nil,
        tool: nil
      })
      |> then(fn
        {:error, _} = error -> error
        ok -> ok
      end)
    end

    test "PT7 an existing skill the writer sees is accepted, on the stable channel by default" do
      w = world()
      publish_skill!(w, "pedro", "projects", "ask-people")

      assert {:ok, r} = by_skill(w, "pedro", %{area: "projects", name: "ask-people"})
      approve!(w, "marta", r.pointer_id)

      assert %{current: %{skill: %{area: "projects", name: "ask-people", channel: :stable}}} =
               get!(w, "pedro", r.pointer_id)
    end

    test "PT7 a missing, an invisible and an archived skill are refused when written" do
      w = world()
      publish_skill!(w, "marta", "secret", "hidden-skill")
      publish_skill!(w, "pedro", "projects", "old-skill")

      assert {:ok, _} =
               Archive.run(w.d, "marta", %{request_id: req(), area: "projects", name: "old-skill"})

      assert {:error, %{code: :not_found, message: missing}} =
               by_skill(w, "pedro", %{area: "projects", name: "nothing-here"})

      assert {:error, %{code: :not_found, message: hidden}} =
               by_skill(w, "pedro", %{area: "secret", name: "hidden-skill"})

      assert hidden =~ "not found"
      assert missing =~ "not found"

      assert {:error, %{code: :skill_archived, message: archived}} =
               by_skill(w, "pedro", %{area: "projects", name: "old-skill"})

      assert archived =~ "archived"
      assert %{total: 0} = search(w, "marta")
    end

    test "PT7 revising to a skill that is not there is refused, and the one that rules stays" do
      w = world()
      r = active!(w)

      assert {:error, %{code: :not_found}} =
               revise(w, "pedro", r.pointer_id, %{
                 skill: %{area: "projects", name: "nothing-here"}
               })

      assert get!(w, "marta", r.pointer_id) |> Map.has_key?(:pending) == false
    end
  end

  describe "forbidden data and the contact (PT8)" do
    test "PT8 a secret in params, procedure or access note is refused saying the kind of data; none is kept" do
      w = world()

      for {field, value} <- [
            {:params, %{"auth" => "token: abcdef123"}},
            {:procedure, "Log in with password = hunter2"},
            {:access_note, "Use the shared account, password: hunter2"}
          ] do
        assert {:error, %{code: :forbidden_data, message: message}} =
                 propose(
                   w,
                   "pedro",
                   %{
                     area: "guarded",
                     destination: w.guarded_system,
                     name: "Caja",
                     description: "d"
                   }
                   |> Map.put(field, value)
                 )

        assert message =~ "Forbidden data"
        assert message =~ "guarded"
      end

      # and in name and description too
      assert {:error, %{code: :forbidden_data, message: message}} =
               propose(w, "pedro", %{
                 area: "guarded",
                 destination: w.guarded_system,
                 description: "Ask a@b.es"
               })

      assert message =~ "email"
      assert %{total: 0} = search(w, "marta")
    end

    test "PT8 the contact of an external person is accepted even where e-mails are forbidden, and is marked personal" do
      w = world()

      {:ok, _} =
        DeclareType.run(w.d, "marta", %{
          request_id: req(),
          area: "guarded",
          name: "persona",
          kind: :person
        })

      person =
        entity!(w, %{area: "guarded", type: "persona", name: "Gestor", person_kind: :external})

      assert {:ok, r} =
               Propose.run(w.d, "pedro", %{
                 request_id: req(),
                 area: "guarded",
                 name: "Gestor",
                 description: "The accountant",
                 destination: person,
                 contact: "gestor@asesoria.es",
                 procedure: "Write to the contact"
               })

      assert %{pending: %{contact: "gestor@asesoria.es", personal_data: ["contact"]}} =
               get!(w, "pedro", r.pointer_id)
    end

    test "PT8 a pointer without a contact says no personal data" do
      w = world()
      r = propose!(w, "pedro")
      refute Map.has_key?(get!(w, "pedro", r.pointer_id).pending, :personal_data)
    end
  end

  describe "visibility (PT9)" do
    test "PT9 who does not see the destination entity gets not_found and nothing in search, whatever the state" do
      w = world()
      # marta sees the entity of the secret area; pedro does not
      assert {:error, %{code: :not_found}} = propose(w, "pedro", %{destination: w.hidden})

      r = propose!(w, "marta", %{destination: w.hidden})
      approve!(w, "marta", r.pointer_id)

      assert {:ok, %{state: :active}} = get(w, "marta", r.pointer_id)
      assert {:error, %{code: :not_found}} = get(w, "pedro", r.pointer_id)
      assert %{pointers: [], total: 0} = search(w, "pedro")
      assert %{total: 1} = search(w, "marta")

      assert [%{ok: false, error: %{code: :not_found}}] =
               decide(w, "pedro", [r.pointer_id], :approve)
    end

    test "PT9 who does not see the area gets not_found, and naming it is area_not_found" do
      w = world()
      secret_entity = w.hidden

      r =
        propose!(w, "marta", %{
          area: "secret",
          destination: secret_entity,
          name: "Hidden",
          description: "d"
        })

      approve!(w, "marta", r.pointer_id)

      assert {:error, %{code: :not_found}} = get(w, "pedro", r.pointer_id)
      assert %{pointers: [], total: 0} = search(w, "pedro")
      assert {:error, %{code: :area_not_found}} = Search.run(w.d, "pedro", %{area: "secret"})
      assert {:error, %{code: :area_not_found}} = propose(w, "pedro", %{area: "secret"})
    end

    test "PT9 a pointer that is not found is the same error as one that does not exist" do
      w = world()
      r = propose!(w, "pedro")
      assert {:error, %{code: :not_found, message: hidden}} = get(w, "ana", r.pointer_id)
      assert {:error, %{code: :not_found, message: missing}} = get(w, "ana", "pointer_missing")

      assert String.replace(hidden, r.pointer_id, "X") ==
               String.replace(missing, "pointer_missing", "X")
    end
  end

  describe "direct edits (PT3)" do
    test "PT3 name and description are changed directly by whoever knows the pointer, with the history" do
      w = world()
      r = active!(w)

      assert {:ok, %{pointer_id: id, changed: [:name, :description]}} =
               update(w, "ana", r.pointer_id, %{
                 name: "ERP customers",
                 description: "Billing and credit"
               })

      assert id == r.pointer_id

      assert %{name: "ERP customers", description: "Billing and credit", history: history} =
               get!(w, "pedro", r.pointer_id)

      assert %{kind: :edited, by: "ana", detail: %{fields: [:name, :description]}} =
               List.last(history)

      # what rules is not touched: no approval, no pending revision
      assert %{current: %{tool: "get_client"}} = get!(w, "marta", r.pointer_id)
      refute Map.has_key?(get!(w, "marta", r.pointer_id), :pending)
      assert "PointerUpdated" in Fixture.event_types(w)
    end

    test "PT3 an author fixes a proposal that waits, and a rejected pointer is not edited" do
      w = world()
      r = propose!(w, "pedro")

      assert {:ok, %{changed: [:description]}} =
               update(w, "pedro", r.pointer_id, %{description: "Better"})

      assert [%{ok: true}] = decide(w, "marta", [r.pointer_id], :reject, %{reason: "No"})

      assert {:error, %{code: :invalid_transition}} =
               update(w, "pedro", r.pointer_id, %{description: "Again"})
    end

    test "PT3 an instruction is not edited here: the error says revise, and an empty update says what to send" do
      w = world()
      r = active!(w)

      assert {:error, %{code: :invalid_input, message: message}} =
               update(w, "pedro", r.pointer_id, %{tool: "other"})

      assert message =~ "revise"

      assert {:error, %{code: :invalid_input, message: message}} =
               update(w, "pedro", r.pointer_id, %{})

      assert message =~ "name or description"
    end

    test "PT3 who does not know the pointer cannot edit it" do
      w = world()
      r = propose!(w, "pedro")
      assert {:error, %{code: :not_found}} = update(w, "ana", r.pointer_id, %{name: "Mine now"})
    end
  end

  describe "changing the instructions (PT4, PT5)" do
    test "PT4 a revision is pending: everybody reads the one that rules, and only its author and the owner see the new one" do
      w = world()
      r = active!(w, %{procedure: "Old way: open the ERP"})

      revision = revise!(w, "ana", r.pointer_id, %{procedure: "New way: use the report"})
      assert %{state: :pending, changed: [:procedure]} = revision
      assert String.starts_with?(revision.revision_id, "ptrr_")

      for actor <- ["pedro", "luis", "rosa"] do
        pointer = get!(w, actor, r.pointer_id)
        assert pointer.current.procedure == "Old way: open the ERP"
        refute Map.has_key?(pointer, :pending)
        refute Enum.any?(pointer.history, &(&1.kind == :revised))
      end

      for actor <- ["ana", "marta"] do
        pointer = get!(w, actor, r.pointer_id)
        assert pointer.current.procedure == "Old way: open the ERP"
        assert pointer.pending.procedure == "New way: use the report"
        assert pointer.pending.state == :pending
        assert Enum.any?(pointer.history, &(&1.kind == :revised))
      end
    end

    test "PT4 approving the revision makes it the one that rules; the pointer stays active" do
      w = world()
      r = active!(w, %{procedure: "Old"})
      revision = revise!(w, "ana", r.pointer_id, %{procedure: "New", tool: "get_customer"})

      assert [%{ok: true, effects: [effect]}] =
               decide(w, "marta", [revision.revision_id], :approve)

      assert effect =~ revision.revision_id

      pointer = get!(w, "pedro", r.pointer_id)
      assert pointer.state == :active
      assert %{procedure: "New", tool: "get_customer", mcp: %{name: "erp-mcp"}} = pointer.current
      refute Map.has_key?(pointer, :pending)

      assert [:proposed, :approved, :revised, :revision_approved] =
               get!(w, "marta", r.pointer_id).history |> Enum.map(& &1.kind)

      assert Enum.any?(db(w).outbox, &(&1.recipient == "ana" and &1.summary =~ "approved"))
    end

    test "PT4 rejecting the revision (with a reason) leaves the one that ruled, and the author reads why" do
      w = world()
      r = active!(w, %{procedure: "Old"})
      revision = revise!(w, "ana", r.pointer_id, %{procedure: "New"})

      assert [%{ok: false, error: %{code: :reason_required}}] =
               decide(w, "marta", [revision.revision_id], :reject)

      assert [%{ok: true}] =
               decide(w, "marta", [revision.revision_id], :reject, %{reason: "Not ready"})

      pointer = get!(w, "ana", r.pointer_id)
      assert pointer.current.procedure == "Old"
      refute Map.has_key?(pointer, :pending)

      assert Enum.any?(
               pointer.history,
               &(&1.kind == :revision_rejected and &1.reason == "Not ready")
             )

      refute Enum.any?(get!(w, "pedro", r.pointer_id).history, &(&1.kind == :revision_rejected))
      assert Enum.any?(db(w).outbox, &(&1.recipient == "ana" and &1.summary =~ "rejected"))

      # a rejected revision frees the place: another one may be proposed
      assert {:ok, %{state: :pending}} = revise(w, "ana", r.pointer_id, %{procedure: "Newer"})
    end

    test "PT4 whoever is not the owner cannot decide a revision, and whoever does not know it finds nothing" do
      w = world()
      r = active!(w)
      revision = revise!(w, "ana", r.pointer_id, %{procedure: "New"})

      assert [%{ok: false, error: %{code: :forbidden}}] =
               decide(w, "ana", [revision.revision_id], :approve)

      assert [%{ok: false, error: %{code: :not_found}}] =
               decide(w, "pedro", [revision.revision_id], :approve)

      assert [%{ok: false, error: %{code: :not_found}}] =
               decide(w, "luis", [revision.revision_id], :approve)
    end

    test "PT13 changes of instructions are decided one by one too" do
      w = world()
      one = active!(w)
      two = active!(w, %{name: "Other"})
      a = revise!(w, "ana", one.pointer_id, %{procedure: "A"})
      b = revise!(w, "ana", two.pointer_id, %{procedure: "B"})

      assert {:error, %{code: :invalid_input, message: message}} =
               Decide.run(w.d, "marta", %{
                 request_id: req(),
                 ids: [a.revision_id, b.revision_id],
                 action: :approve
               })

      assert message =~ "one by one"
    end

    test "PT5 a second revision while one waits is refused, and the error says which" do
      w = world()
      r = active!(w)
      first = revise!(w, "ana", r.pointer_id, %{procedure: "One"})

      assert {:error, %{code: :revision_pending, message: message}} =
               revise(w, "pedro", r.pointer_id, %{procedure: "Two"})

      assert message =~ first.revision_id
      assert message =~ "Only one"

      assert length(Enum.filter(OMap.values(db(w).pointer_revisions), &(&1.state == :pending))) ==
               1
    end

    test "PT5 the first instructions of a proposed pointer wait with it: no revision until it is active" do
      w = world()
      r = propose!(w, "pedro")

      assert {:error, %{code: :revision_pending, message: message}} =
               revise(w, "pedro", r.pointer_id, %{procedure: "x"})

      assert message =~ r.revision_id
      assert message =~ "decide"
    end

    test "PT5 the first revision is not decided apart from its pointer" do
      w = world()
      r = propose!(w, "pedro")

      assert [%{ok: false, error: %{code: :invalid_transition, message: message}}] =
               decide(w, "marta", [r.revision_id], :approve)

      assert message =~ r.pointer_id
      assert %{state: :proposed, pending: %{state: :pending}} = get!(w, "marta", r.pointer_id)
    end

    test "PT4 a revision must keep what the destination needs, and must change something" do
      w = world()
      r = active!(w)

      assert {:error, %{code: :invalid_input, message: message}} =
               revise(w, "ana", r.pointer_id, %{tool: ""})

      assert message =~ "tool"

      assert {:error, %{code: :invalid_input, message: message}} =
               revise(w, "ana", r.pointer_id, %{tool: "get_client"})

      assert message =~ "Nothing changes"

      assert {:error, %{code: :invalid_input, message: message}} =
               revise(w, "ana", r.pointer_id, %{})

      assert message =~ "revise needs"
    end

    test "PT4 only a proposed or active pointer takes a revision; a secret in the change is refused" do
      w = world()
      p = propose!(w, "pedro")
      decide(w, "marta", [p.pointer_id], :reject, %{reason: "No"})

      assert {:error, %{code: :invalid_transition}} =
               revise(w, "pedro", p.pointer_id, %{procedure: "x"})

      g =
        propose!(w, "marta", %{
          area: "guarded",
          destination: w.guarded_system,
          name: "G",
          description: "d"
        })

      approve!(w, "marta", g.pointer_id)

      assert {:error, %{code: :forbidden_data}} =
               revise(w, "marta", g.pointer_id, %{procedure: "password: hunter2"})
    end

    test "PT4 clearing a field with an empty text works when the destination does not need it" do
      w = world()
      r = active!(w, %{procedure: "Old"})
      revise!(w, "ana", r.pointer_id, %{procedure: ""})
      pointer = get!(w, "marta", r.pointer_id)
      assert pointer.current.procedure == "Old"
      refute Map.has_key?(pointer.pending, :procedure)
    end
  end

  describe "search (PT10)" do
    test "PT10 finds by words of the name, of the description, by area and by state, in pages of at most 20" do
      w = world()

      for n <- 1..25 do
        r =
          propose!(w, "pedro", %{
            name: "Pointer #{String.pad_leading("#{n}", 2, "0")}",
            description: if(n == 7, do: "Only this one talks about invoices", else: "Billing")
          })

        approve!(w, "marta", r.pointer_id)
      end

      first = search(w, "ana")
      assert first.total == 25
      assert length(first.pointers) == 20
      assert first.next_cursor

      second = search(w, "ana", %{cursor: first.next_cursor})
      assert length(second.pointers) == 5
      assert second.next_cursor == nil
      ids = Enum.map(first.pointers ++ second.pointers, & &1.id)
      assert ids == Enum.uniq(ids)
      assert length(ids) == 25

      assert %{total: 1, pointers: [%{name: "Pointer 07"}]} =
               search(w, "ana", %{text: "invoices"})

      assert %{total: 1, pointers: [%{name: "Pointer 12"}]} =
               search(w, "ana", %{name: "pointer 12"})

      assert %{total: 25} = search(w, "ana", %{area: "projects", state: :active})
      assert %{total: 0} = search(w, "ana", %{state: :proposed})
      assert %{total: 0} = search(w, "ana", %{text: "nothing like this"})
    end

    test "PT10 a pointer in a list comes with no instructions" do
      w = world()
      r = active!(w, %{procedure: "SECRET-STEPS"})
      %{pointers: [one]} = search(w, "ana")
      assert one.id == r.pointer_id
      refute inspect(one) =~ "SECRET-STEPS"
      refute Map.has_key?(one, :current)
    end

    test "PG1 PG2 pointer search takes up to 100, 20 by default, and walks them all" do
      w = world()
      for n <- 1..101, do: active!(w, %{name: "Source #{1000 + n}"})

      assert length(search(w, "ana").pointers) == 20
      first = search(w, "ana", %{limit: 100})
      assert %{total: 101, next_cursor: cursor} = first
      assert length(first.pointers) == 100
      rest = search(w, "ana", %{limit: 100, cursor: cursor})
      assert rest.next_cursor == nil
      assert length(Enum.uniq_by(first.pointers ++ rest.pointers, & &1.id)) == 101

      for bad <- [0, 101] do
        assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 100"}} =
                 Search.run(w.d, "ana", %{limit: bad})
      end
    end

    test "PT10 a limit under 1 is refused and a cursor must be one of ours" do
      w = world()
      assert {:error, %{code: :invalid_input}} = Search.run(w.d, "ana", %{limit: 0})
      assert {:error, %{code: :invalid_cursor}} = Search.run(w.d, "ana", %{cursor: "nope"})
      assert {:error, %{code: :invalid_input}} = Search.run(w.d, "ana", %{state: :weird})
    end

    test "PT10 the pending and rejected ones are found only by who reviews them" do
      w = world()
      mine = propose!(w, "pedro", %{name: "Mine"})
      other = propose!(w, "ana", %{name: "Hers"})
      decide(w, "marta", [other.pointer_id], :reject, %{reason: "No"})

      assert %{total: 1, pointers: [%{id: id}]} = search(w, "pedro")
      assert id == mine.pointer_id
      assert %{total: 1} = search(w, "ana", %{state: :rejected})
      assert %{total: 2} = search(w, "marta")
      assert %{total: 1} = search(w, "marta", %{state: :rejected})
    end
  end

  describe "events and idempotency (PT12, PT14)" do
    test "PT12 every change leaves an event, and none carries the text of an instruction" do
      w = world()

      r =
        active!(w, %{
          procedure: "UNIQUE-PROCEDURE-TEXT",
          params: %{"customer" => "UNIQUE-PARAM-VALUE"},
          access_note: "UNIQUE-ACCESS-NOTE",
          locator: "https://unique-locator.example"
        })

      revision =
        revise!(w, "ana", r.pointer_id, %{
          procedure: "UNIQUE-NEW-PROCEDURE",
          tool: "unique_new_tool"
        })

      decide(w, "marta", [revision.revision_id], :reject, %{reason: "No"})
      update(w, "ana", r.pointer_id, %{description: "Other"})

      types = Fixture.event_types(w)

      for type <-
            ~w(PointerProposed PointerApproved PointerRevised PointerRejected PointerUpdated),
          do: assert(type in types, "missing #{type}")

      pointer_events = Enum.filter(db(w).events, &String.starts_with?(&1.stream, "pointer:"))
      assert length(pointer_events) >= 5
      assert Enum.all?(pointer_events, &(&1.area == "projects"))

      text = inspect(pointer_events)

      for marker <- ~w(UNIQUE-PROCEDURE-TEXT UNIQUE-PARAM-VALUE UNIQUE-ACCESS-NOTE unique-locator
                       UNIQUE-NEW-PROCEDURE unique_new_tool get_client erp-mcp) do
        refute text =~ marker, "an event carries #{marker}"
      end

      # the notices to the owner carry the name, never the instructions
      refute inspect(db(w).outbox) =~ "UNIQUE-PROCEDURE-TEXT"
    end

    test "PT14 repeating a request id answers the same and creates nothing more" do
      w = world()

      cmd = %{
        request_id: req(),
        area: "projects",
        name: "ERP clients",
        description: "Billing",
        destination: w.erp,
        mcp: %{name: "erp-mcp"},
        tool: "get_client"
      }

      assert {:ok, first} = Propose.run(w.d, "pedro", cmd)
      assert {:ok, ^first} = Propose.run(w.d, "pedro", cmd)
      assert OMap.size(db(w).pointers) == 1
      assert OMap.size(db(w).pointer_revisions) == 1

      approve!(w, "marta", first.pointer_id)

      edit = %{request_id: req(), id: first.pointer_id, description: "Changed"}
      assert {:ok, one} = Update.run(w.d, "ana", edit)
      assert {:ok, ^one} = Update.run(w.d, "ana", edit)

      change = %{request_id: req(), id: first.pointer_id, procedure: "New"}
      assert {:ok, two} = Revise.run(w.d, "ana", change)
      assert {:ok, ^two} = Revise.run(w.d, "ana", change)
      assert OMap.size(db(w).pointer_revisions) == 2

      history = get!(w, "marta", first.pointer_id).history
      assert Enum.count(history, &(&1.kind == :edited)) == 1
      assert Enum.count(history, &(&1.kind == :revised)) == 1
    end
  end

  describe "the review queue (PT13)" do
    defp queue(w, actor, cmd \\ %{}) do
      {:ok, %{review: review}} = Explore.run(w.d, actor, Map.merge(%{mode: :to_review}, cmd))
      review
    end

    test "PT13 the owner finds proposed pointers and changes of instructions, with what to decide on" do
      w = world()
      proposed = propose!(w, "pedro", %{name: "Waiting"})
      active = active!(w, %{name: "Active", procedure: "Old"})
      revision = revise!(w, "ana", active.pointer_id, %{procedure: "New"})

      q = queue(w, "marta")
      assert q.totals.pointers == 1
      assert q.totals.pointer_revisions == 1

      assert [%{id: id, name: "Waiting", author: "pedro", instructions: %{tool: "get_client"}}] =
               q.pointers

      assert id == proposed.pointer_id

      assert [%{id: rid, pointer_id: pid, changed: [:procedure], instructions: new, current: old}] =
               q.pointer_revisions

      assert rid == revision.revision_id
      assert pid == active.pointer_id
      assert new.procedure == "New"
      assert old.procedure == "Old"

      # who cannot approve has nothing to review
      for actor <- ["pedro", "ana", "luis"] do
        q = queue(w, actor)
        assert q.pointers == [] and q.pointer_revisions == []
        assert q.totals.pointers == 0 and q.totals.pointer_revisions == 0
      end

      approve!(w, "marta", proposed.pointer_id)
      approve!(w, "marta", revision.revision_id)
      q = queue(w, "marta")
      assert q.totals.pointers == 0 and q.totals.pointer_revisions == 0
    end

    test "PT13 the queue pages them like the others, with list and the cursor of that list" do
      w = world()
      for n <- 1..3, do: propose!(w, "pedro", %{name: "P#{n}"})

      q = queue(w, "marta", %{limit: 2})
      assert length(q.pointers) == 2
      assert q.totals.pointers == 3
      assert cursor = q.next_cursor[:pointers]

      rest = queue(w, "marta", %{list: :pointers, cursor: cursor, limit: 2})
      assert length(rest.pointers) == 1
      assert rest.proposals == []
    end

    test "PT13 a pointer whose destination the owner does not see is not in their queue, and they cannot decide it" do
      w = world()
      # ana owns building-solutions and does not see the secret area; marta sees both
      r =
        propose!(w, "marta", %{
          area: "building-solutions",
          destination: w.hidden,
          name: "Black box",
          description: "d"
        })

      assert queue(w, "ana").totals.pointers == 0
      assert queue(w, "ana").pointers == []

      assert [%{ok: false, error: %{code: :not_found}}] =
               decide(w, "ana", [r.pointer_id], :approve)

      assert {:error, %{code: :not_found}} = get(w, "ana", r.pointer_id)
    end
  end
end
