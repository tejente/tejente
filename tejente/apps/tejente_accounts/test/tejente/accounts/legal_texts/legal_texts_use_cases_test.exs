defmodule Tejente.Accounts.LegalTexts.UseCasesTest do
  @moduledoc "LT2-LT6: the publications of the legal texts of the instance."
  use ExUnit.Case, async: true

  alias Tejente.Accounts.LegalTexts.Application.{
    CurrentPublication,
    ListPublications,
    PublishLegalTexts,
    ReadPublication
  }

  alias Tejente.Accounts.Test.InMemoryPublicationRepository
  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Shared.Actor

  @permission "accounts.legal_texts.manage"
  @author "7d3f0f5e-0b9e-4a0e-9b0a-2f2a3c1f9a11"

  defmodule Clock do
    @moduledoc false
    def utc_now, do: ~U[2026-12-25 10:00:00.000000Z]
  end

  defp deps, do: %{repository: InMemoryPublicationRepository, clock: Clock}
  defp owner, do: Actor.user(@author, [@permission])

  defp input(changes) do
    Map.merge(
      %{
        actor: owner(),
        based_on: 0,
        operator_name: "Estudio",
        operator_contact: "legal@estudio.example",
        terms_en: "Terms",
        terms_es: "",
        privacy_en: "Privacy",
        privacy_es: ""
      },
      changes
    )
  end

  defp publish(changes \\ %{}), do: PublishLegalTexts.run(input(changes), deps())
  defp current, do: elem(CurrentPublication.run(%{}, deps()), 1)

  test "LT2 publishing creates the next number, with who and when, and keeps the one before" do
    assert current() == nil
    assert {:ok, {:published, %{number: 1, published_by: @author} = first}} = publish()
    assert first.published_at == Clock.utc_now()
    assert first.terms_es == nil and first.privacy_es == nil

    assert {:ok, {:published, %{number: 2}}} = publish(%{based_on: 1, terms_en: "Terms two"})
    assert current().terms_en == "Terms two"

    assert {:ok, %{terms_en: "Terms"}} =
             ReadPublication.run(%{actor: owner(), number: 1}, deps())
  end

  test "LT6 after three the history has the three, and the same again adds none" do
    for {based_on, text} <- [{0, "a"}, {1, "b"}, {2, "c"}],
        do: {:ok, {:published, _}} = publish(%{based_on: based_on, terms_en: text})

    same = %{based_on: 3, terms_en: "  c\r\n", operator_name: " Estudio "}
    assert {:ok, {:unchanged, %{number: 3}}} = publish(same)

    assert {:ok, history} = ListPublications.run(%{actor: owner()}, deps())
    assert Enum.map(history, & &1.number) == [3, 2, 1]
    assert Enum.all?(history, &(&1.published_by == @author))

    for {number, text} <- [{1, "a"}, {2, "b"}, {3, "c"}] do
      assert {:ok, %{terms_en: ^text}} =
               ReadPublication.run(%{actor: owner(), number: number}, deps())
    end

    assert ReadPublication.run(%{actor: owner(), number: 9}, deps()) == {:error, :not_found}
  end

  test "LT5 from a number that is no longer the last, nothing is published" do
    {:ok, _} = publish()
    assert publish(%{terms_en: "Mine"}) == {:error, {:stale, 1}}
    assert publish(%{based_on: 7}) == {:error, {:stale, 1}}
    assert publish(%{based_on: nil}) == {:error, {:stale, 1}}
    assert current().terms_en == "Terms"
  end

  test "LT3 name, contact and both English texts are required" do
    changes = %{operator_name: " ", operator_contact: nil, terms_en: "\n", privacy_en: ""}

    assert publish(changes) ==
             {:error,
              {:invalid_fields,
               [
                 operator_name: :required,
                 operator_contact: :required,
                 terms_en: :required,
                 privacy_en: :required
               ]}}

    assert current() == nil
  end

  test "LT3 the contact is an e-mail or an https address" do
    for bad <- [
          "somebody",
          "a@b",
          "http://estudio.example",
          "javascript:alert(1)",
          "https://",
          "a b@c.example",
          "<a@b.example>"
        ] do
      assert publish(%{operator_contact: bad}) ==
               {:error, {:invalid_fields, [operator_contact: :format]}},
             bad
    end

    for {good, based_on} <- Enum.with_index(["a@b.example", "https://estudio.example/legal"]) do
      assert {:ok, {:published, _}} = publish(%{based_on: based_on, operator_contact: good})
    end
  end

  test "LT3 a text over 50,000 characters or a name over 200 is refused with the limit, not cut" do
    for field <- [:terms_en, :terms_es, :privacy_en, :privacy_es] do
      assert publish(%{field => String.duplicate("á", 50_001)}) ==
               {:error, {:invalid_fields, [{field, {:too_long, 50_000}}]}}
    end

    for field <- [:operator_name, :operator_contact] do
      assert publish(%{field => "https://" <> String.duplicate("a", 200)}) ==
               {:error, {:invalid_fields, [{field, {:too_long, 200}}]}}
    end

    assert current() == nil

    assert {:ok, {:published, %{terms_en: text}}} =
             publish(%{terms_en: String.duplicate("á", 50_000)})

    assert String.length(text) == 50_000
  end

  # the database counts code points: what a person sees as one character may be several of them
  test "LT3 the limits count code points, not what is seen as one character" do
    decomposed = "e\u0301"
    family = "\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}"

    for name <- [String.duplicate(decomposed, 150), String.duplicate(family, 40)] do
      assert publish(%{operator_name: name}) ==
               {:error, {:invalid_fields, [operator_name: {:too_long, 200}]}}
    end

    contact = "https://estudio.example/" <> String.duplicate(decomposed, 100)

    assert publish(%{operator_contact: contact}) ==
             {:error, {:invalid_fields, [operator_contact: {:too_long, 200}]}}

    for field <- [:terms_en, :terms_es, :privacy_en, :privacy_es],
        # one character for a reader, and 50,001 or two million code points
        marks <- [50_000, 2_000_000] do
      assert publish(%{field => "a" <> String.duplicate("\u0301", marks)}) ==
               {:error, {:invalid_fields, [{field, {:too_long, 50_000}}]}}
    end

    assert current() == nil

    at_the_limit = %{
      operator_name: String.duplicate(decomposed, 100),
      terms_en: "a" <> String.duplicate("\u0301", 49_999)
    }

    assert {:ok, {:published, _}} = publish(at_the_limit)
  end

  test "LT3 a NUL or what is not UTF-8 is refused in any field" do
    fields = [:operator_name, :operator_contact, :terms_en, :terms_es, :privacy_en, :privacy_es]

    for field <- fields, bad <- [<<0>>, "a@b.example" <> <<0>>, <<0xFF>>, "a" <> <<0xC3>>] do
      assert publish(%{field => bad}) == {:error, {:invalid_fields, [{field, :format}]}},
             inspect({field, bad})
    end

    assert current() == nil
  end

  test "LT4 without the permission nothing is published nor read" do
    member = Actor.user("m", Roles.effective_permissions([]))
    key = Actor.agent("k", @author, [@permission])

    for actor <- [member, Actor.anonymous(), nil] do
      assert publish(%{actor: actor}) == {:error, {:forbidden, @permission}}

      assert ListPublications.run(%{actor: actor}, deps()) ==
               {:error, {:forbidden, @permission}}

      assert ReadPublication.run(%{actor: actor, number: 1}, deps()) ==
               {:error, {:forbidden, @permission}}
    end

    # there is no API to change the texts: a key that carries the permission publishes nothing
    assert publish(%{actor: key}) == {:error, {:forbidden, @permission}}
    assert current() == nil
  end

  test "LT4 the instance account holds the permission; members and administrators of a network do not" do
    assert @permission in Roles.permissions_for(["instance_admin"])
    refute @permission in Roles.permissions_for(["operator"])
    refute @permission in Roles.implicit_permissions()
    refute @permission in Roles.network_admin_permissions()
    refute @permission in Roles.full_permissions(["instance_admin"])
  end
end
