defmodule Tejente.Accounts.Integration.LegalPublicationLimitsTest do
  @moduledoc "LT3 on the real table: what the limits let through is stored, what they refuse never reaches it."
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.LegalTexts.Application.{CurrentPublication, PublishLegalTexts}
  alias Tejente.Shared.Actor

  defp publish(changes) do
    PublishLegalTexts.run(
      Map.merge(
        %{
          actor: Actor.user(Ecto.UUID.generate(), ["accounts.legal_texts.manage"]),
          based_on: 0,
          operator_name: "Estudio",
          operator_contact: "legal@estudio.example",
          terms_en: "Terms",
          privacy_en: "Privacy"
        },
        changes
      )
    )
  end

  test "LT3 values at the limit in multi-byte code points are stored whole" do
    # two bytes and four bytes a code point
    name = String.duplicate("e\u0301", 100)
    contact = "https://estudio.example/" <> String.duplicate("\u{1F600}", 176)
    text = String.duplicate("\u{1F600}", 50_000)

    changes = %{
      operator_name: name,
      operator_contact: contact,
      terms_en: text,
      terms_es: text,
      privacy_en: text,
      privacy_es: text
    }

    assert {:ok, {:published, _}} = publish(changes)
    assert {:ok, stored} = CurrentPublication.run(%{})
    assert Map.take(stored, Map.keys(changes)) == changes
  end

  test "LT3 what the table could not hold is refused before it" do
    long = String.duplicate("e\u0301", 150)

    assert publish(%{operator_name: long}) ==
             {:error, {:invalid_fields, [operator_name: {:too_long, 200}]}}

    assert publish(%{operator_name: "a" <> <<0>>}) ==
             {:error, {:invalid_fields, [operator_name: :format]}}

    assert CurrentPublication.run(%{}) == {:ok, nil}
  end
end
