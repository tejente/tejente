defmodule Tejente.Accounts.Test.LegalPublicationContract do
  @moduledoc "LT2: what every `PublicationRepository` must do; the in-memory and the Ecto adapters run it."

  defmacro __using__(repository: repository) do
    quote do
      alias Tejente.Accounts.LegalTexts.Domain.Publication

      @store unquote(repository)
      @author "7d3f0f5e-0b9e-4a0e-9b0a-2f2a3c1f9a11"

      defp publication(number, changes \\ %{}) do
        struct!(
          Publication,
          Map.merge(
            %{
              number: number,
              operator_name: "Estudio",
              operator_contact: "legal@estudio.example",
              terms_en: "Terms #{number}",
              terms_es: nil,
              privacy_en: "Privacy #{number}",
              privacy_es: "Privacidad",
              published_by: @author,
              published_at: ~U[2026-12-25 10:00:00.000000Z]
            },
            changes
          )
        )
      end

      test "LT2 contract: none yet" do
        assert @store.latest() == nil
        assert @store.find(1) == nil
        assert @store.history() == []
      end

      test "LT2 contract: the last one is in force and every one is kept as it was" do
        first = publication(1)
        second = publication(2, %{terms_es: "Condiciones"})
        assert @store.insert(first) == :ok
        assert @store.insert(second) == :ok
        assert @store.latest() == second
        assert @store.find(1) == first

        assert @store.history() == [
                 %{number: 2, published_by: @author, published_at: second.published_at},
                 %{number: 1, published_by: @author, published_at: first.published_at}
               ]
      end

      test "LT5 contract: a number is taken once and never rewritten" do
        first = publication(1)
        assert @store.insert(first) == :ok
        assert @store.insert(publication(1, %{terms_en: "Other"})) == {:error, :taken}
        assert @store.latest() == first
      end
    end
  end
end
