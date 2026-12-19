defmodule Tejente.Knowledge.PointersDomainTest do
  @moduledoc "PT3–PT6, PT8 (ADR-061): the pure rules of a pointer and of the revisions of its instructions."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRevision}

  @at ~U[2026-12-17 10:00:00Z]
  @later ~U[2026-12-17 11:00:00Z]

  defp pointer(fields \\ %{}) do
    {:ok, pointer} =
      Pointer.propose(
        Map.merge(
          %{
            id: "pointer_1",
            area: "projects",
            name: "ERP clients",
            description: "Billing data of the clients: who pays, how much, since when",
            destination: "entity_erp",
            by: "marta",
            at: @at
          },
          fields
        )
      )

    pointer
  end

  @system %{mcp: %{name: "erp-mcp", source: "internal catalog"}, tool: "get_client"}

  defp revision(profile, fields) do
    PointerRevision.propose(
      Map.merge(
        %{id: "ptrr_1", pointer_id: "pointer_1", area: "projects", by: "marta", at: @at},
        fields
      ),
      profile
    )
  end

  defp revision!(profile, fields) do
    {:ok, revision} = revision(profile, fields)
    revision
  end

  defp change(base, given, profile \\ :system),
    do:
      PointerRevision.change(
        base,
        given,
        %{id: "ptrr_2", pointer_id: "pointer_1", area: "projects", by: "pedro", at: @later},
        profile
      )

  describe "the pointer" do
    test "PT1 it is born proposed, with who proposed it, its destination and a history entry" do
      p = pointer()

      assert %Pointer{state: :proposed, proposer: "marta", destination: "entity_erp"} = p
      assert [%{kind: :proposed, by: "marta", at: @at}] = p.history
      refute Pointer.public?(p)
      assert p.last_verified_at == nil and p.health == nil
    end

    test "PT3 name and description are required and have a limit" do
      for {field, value, message} <- [
            {:name, "", "name is required"},
            {:name, String.duplicate("n", 201), "at most 200"},
            {:description, nil, "description is required"},
            {:description, String.duplicate("d", 1001), "at most 1000"},
            {:destination, nil, "destination is required"}
          ] do
        assert {:error, %{code: :invalid_input, message: m}} =
                 Pointer.propose(
                   %{
                     id: "pointer_1",
                     area: "projects",
                     name: "ok",
                     description: "ok",
                     destination: "entity_erp",
                     by: "marta",
                     at: @at
                   }
                   |> Map.put(field, value)
                 )

        assert m =~ message
      end
    end

    test "PT3 editing name and description is direct, says what changed and who did it" do
      assert {:ok, {edited, [:name, :description]}} =
               Pointer.edit(
                 pointer(),
                 %{name: "  ERP customers ", description: "Billing data"},
                 %{by: "pedro", at: @later}
               )

      assert edited.name == "ERP customers"
      assert edited.updated_at == @later

      assert %{
               kind: :edited,
               by: "pedro",
               detail: %{fields: [:name, :description], changes: changes}
             } =
               List.last(edited.history)

      assert changes.name == %{from: "ERP clients", to: "ERP customers"}
    end

    test "PT3 changing nothing writes nothing, and a rejected or retired pointer is not edited" do
      p = pointer()
      assert {:ok, {^p, []}} = Pointer.edit(p, %{name: "ERP clients"}, %{by: "pedro", at: @later})

      {:ok, rejected} = Pointer.reject(p, "ana", @later, "not needed")

      assert {:error, %{code: :invalid_transition}} =
               Pointer.edit(rejected, %{name: "x"}, %{by: "pedro", at: @later})

      assert {:error, %{code: :invalid_transition}} =
               Pointer.edit(%{p | state: :retired}, %{name: "x"}, %{by: "pedro", at: @later})

      assert {:error, %{code: :invalid_input}} =
               Pointer.edit(p, %{name: " "}, %{by: "pedro", at: @later})
    end

    test "PT2 the owner approves a proposed one; rejecting needs a reason; nothing is decided twice" do
      p = pointer()

      assert {:ok, %Pointer{state: :active, decided_by: "ana"} = approved} =
               Pointer.approve(p, "ana", @later)

      assert Pointer.public?(approved)
      assert %{kind: :approved, by: "ana"} = List.last(approved.history)

      assert {:error, %{code: :invalid_transition}} = Pointer.approve(approved, "ana", @later)
      assert {:error, %{code: :reason_required}} = Pointer.reject(p, "ana", @later, "  ")

      assert {:ok, %Pointer{state: :rejected, reason: "Not ours"} = rejected} =
               Pointer.reject(p, "ana", @later, " Not ours ")

      assert %{kind: :rejected, reason: "Not ours"} = List.last(rejected.history)
      assert {:error, %{code: :invalid_transition}} = Pointer.reject(rejected, "ana", @later, "x")
    end

    test "PT5 the entries about a revision that is not public yet are marked private" do
      assert Pointer.private_kind?(:revised)
      assert Pointer.private_kind?(:revision_rejected)
      refute Pointer.private_kind?(:revision_approved)
      refute Pointer.private_kind?(:edited)
    end
  end

  describe "what each destination needs (PT6)" do
    test "PT6 a system needs mcp and tool" do
      assert {:ok, %PointerRevision{state: :pending, mcp: %{name: "erp-mcp"}, tool: "get_client"}} =
               revision(:system, @system)

      assert {:error, %{code: :invalid_input, message: message}} =
               revision(:system, %{mcp: %{name: "erp-mcp"}})

      assert message =~ "needs tool"

      assert {:error, %{message: message}} = revision(:system, %{tool: "get_client"})
      assert message =~ "needs mcp"

      assert {:error, %{message: message}} = revision(:system, %{})
      assert message =~ "mcp and tool"
    end

    test "PT6 a member person and a custody document need nothing" do
      assert {:ok, %PointerRevision{}} = revision(:member, %{})
      assert {:ok, %PointerRevision{}} = revision(:custody, %{})
    end

    test "PT6 an external person needs contact and a skill or a procedure" do
      assert {:error, %{message: message}} = revision(:external_person, %{procedure: "Ask them"})
      assert message =~ "needs contact"

      assert {:error, %{message: message}} = revision(:external_person, %{contact: "a@b.es"})
      assert message =~ "skill or procedure"

      assert {:ok, %PointerRevision{contact: "a@b.es"}} =
               revision(:external_person, %{contact: "a@b.es", procedure: "Ask them"})

      assert {:ok, %PointerRevision{}} =
               revision(:external_person, %{
                 contact: "a@b.es",
                 skill: %{area: "projects", name: "ask-people"}
               })
    end

    test "PT6 an external document needs a skill or a procedure, a generic entity a procedure" do
      assert {:error, %{message: message}} = revision(:external_document, %{})
      assert message =~ "skill or procedure"
      assert {:ok, _} = revision(:external_document, %{procedure: "Open the shared drive"})

      assert {:error, %{message: message}} =
               revision(:generic, %{skill: %{area: "projects", name: "x-skill"}})

      assert message =~ "needs procedure"
      assert {:ok, _} = revision(:generic, %{procedure: "Open the shared drive"})
    end

    test "PT6 the profile comes from the kind of the entity and its person or document kind" do
      assert PointerRevision.profile(:system, nil) == :system
      assert PointerRevision.profile(:person, :member) == :member
      assert PointerRevision.profile(:person, :external) == :external_person
      assert PointerRevision.profile(:document, :custody) == :custody
      assert PointerRevision.profile(:document, :external) == :external_document
      assert PointerRevision.profile(:generic, nil) == :generic
    end
  end

  describe "the fields" do
    test "PT4 the fields are normalized: trimmed text, a skill on the stable channel by default" do
      r =
        revision!(:generic, %{
          procedure: "  Open it  ",
          locator: " https://erp.example/clients ",
          skill: %{area: "projects", name: "erp-lookup"},
          params: %{customer: " {externalId} "},
          access_note: "Shared account of finance"
        })

      assert r.procedure == "Open it"
      assert r.locator == "https://erp.example/clients"
      assert r.skill == %{area: "projects", name: "erp-lookup", channel: :stable}
      assert r.params == %{"customer" => "{externalId}"}
      assert r.access_note == "Shared account of finance"
    end

    test "PT4 a text that is too long or not a text is refused naming the field" do
      for {fields, field} <- [
            {%{procedure: String.duplicate("p", 4001)}, "procedure"},
            {%{access_note: String.duplicate("a", 1001)}, "access_note"},
            {%{locator: String.duplicate("l", 501)}, "locator"},
            {%{contact: String.duplicate("c", 201)}, "contact"},
            {%{procedure: 5}, "procedure"},
            {%{params: %{"a" => 1}}, "params"},
            {%{params: %{"" => "x"}}, "params"},
            {%{params: Map.new(1..21, &{"k#{&1}", "v"})}, "params"},
            {%{skill: %{name: "only-name"}}, "skill"},
            {%{skill: %{area: "projects", name: "x-y", channel: "nightly"}}, "skill.channel"},
            {%{mcp: %{source: "somewhere"}}, "mcp"},
            {%{mcp: "erp-mcp"}, "mcp"}
          ] do
        assert {:error, %{code: :invalid_input, message: message}} =
                 revision(:generic, Map.merge(%{procedure: "ok"}, fields))

        assert message =~ field
      end
    end

    test "PT8 contact is personal data: the module says so" do
      assert PointerRevision.personal_fields() == [:contact]
    end

    test "PT8 the texts the area detector reads are params (keys and values), procedure and access_note" do
      fields = %{
        params: %{"token" => "abc"},
        procedure: "Open it",
        access_note: "Shared account",
        contact: "a@b.es",
        locator: "https://x.example"
      }

      assert Enum.sort(PointerRevision.forbidden_texts(fields)) ==
               Enum.sort(["token", "abc", "Open it", "Shared account"])
    end
  end

  describe "changing the instructions (PT4, PT5)" do
    test "PT4 a change replaces field by field what rules now and is pending" do
      base = %{revision!(:system, Map.merge(@system, %{procedure: "Old"})) | state: :approved}

      assert {:ok, %PointerRevision{id: "ptrr_2", state: :pending, author: "pedro"} = r} =
               change(base, %{procedure: "New", tool: "get_customer"})

      assert r.procedure == "New"
      assert r.tool == "get_customer"
      # what was not sent stays
      assert r.mcp == %{name: "erp-mcp", source: "internal catalog"}
    end

    test "PT4 an empty text clears a field, unless the destination needs it" do
      base = %{revision!(:system, Map.merge(@system, %{procedure: "Old"})) | state: :approved}

      assert {:ok, %PointerRevision{procedure: nil}} = change(base, %{procedure: ""})
      assert {:error, %{message: message}} = change(base, %{tool: ""})
      assert message =~ "needs tool"
    end

    test "PT4 what does not change is not a revision" do
      base = %{revision!(:system, Map.merge(@system, %{procedure: "Old"})) | state: :approved}

      assert {:error, %{code: :invalid_input, message: message}} =
               change(base, %{procedure: "Old", tool: "get_client"})

      assert message =~ "Nothing changes"
    end

    test "PT4 the last approved revision rules, and one that waits is not it" do
      one = %{revision!(:system, @system) | state: :approved}
      two = %{revision!(:system, @system) | id: "ptrr_2", state: :approved}
      three = %{revision!(:system, @system) | id: "ptrr_3"}
      four = %{revision!(:system, @system) | id: "ptrr_4", state: :rejected}

      assert PointerRevision.current([one, two, three, four]).id == "ptrr_2"
      assert PointerRevision.pending([one, two, three, four]).id == "ptrr_3"
      assert PointerRevision.current([three]) == nil
      assert PointerRevision.pending([one, two]) == nil
    end

    test "PT2 a revision is approved or rejected once, and rejecting needs a reason" do
      r = revision!(:system, @system)

      assert {:ok, %PointerRevision{state: :approved, decided_by: "ana"} = approved} =
               PointerRevision.approve(r, "ana", @later)

      assert {:error, %{code: :invalid_transition}} =
               PointerRevision.approve(approved, "ana", @later)

      assert {:error, %{code: :reason_required}} = PointerRevision.reject(r, "ana", @later, "")

      assert {:ok, %PointerRevision{state: :rejected, reason: "Wrong tool"}} =
               PointerRevision.reject(r, "ana", @later, "Wrong tool")

      assert {:error, %{code: :invalid_transition}} =
               PointerRevision.reject(approved, "ana", @later, "late")
    end

    test "PT4 diff names the fields that differ" do
      a = PointerRevision.instructions(revision!(:system, @system))
      b = PointerRevision.instructions(revision!(:system, Map.put(@system, :tool, "other")))
      assert PointerRevision.diff(a, b) == [:tool]
      assert PointerRevision.diff(a, a) == []
    end
  end
end
