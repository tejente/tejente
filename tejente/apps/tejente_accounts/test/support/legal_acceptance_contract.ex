defmodule Tejente.Accounts.Test.LegalAcceptanceContract do
  @moduledoc """
  LT11, LT14, LT18: what every `AcceptanceRepository` must do; the in-memory and the Ecto adapters run it. The test
  that uses it defines `account(roles)`, which makes an account and answers its id, and `publish(number)`.
  """

  defmacro __using__(repository: repository) do
    quote do
      alias Tejente.Accounts.LegalTexts.Domain.Acceptance

      @acceptances unquote(repository)
      @platform ["admin", "operator"]

      defp acceptance(user_id, number, changes \\ %{}) do
        struct!(
          Acceptance,
          Map.merge(
            %{
              user_id: user_id,
              number: number,
              hash: String.duplicate("a", 64),
              locale: "en",
              accepted_at: ~U[2026-12-25 10:00:00.000000Z]
            },
            changes
          )
        )
      end

      defp later, do: %{accepted_at: ~U[2026-12-26 10:00:00.000000Z]}

      test "LT11 contract: kept as given, and none for who has none" do
        id = account([])
        assert @acceptances.find(id, 1) == nil
        assert @acceptances.latest(id) == nil

        given = acceptance(id, 1, %{locale: "es"})
        assert @acceptances.add(given) == :ok
        assert @acceptances.find(id, 1) == given
        assert @acceptances.latest(id) == given
      end

      test "LT11 contract: a publication accepted again keeps the first date" do
        id = account([])
        first = acceptance(id, 1)
        assert @acceptances.add(first) == :ok

        again = acceptance(id, 1, Map.merge(later(), %{locale: "es", hash: "other"}))
        assert @acceptances.add(again) == :ok
        assert @acceptances.find(id, 1) == first
        assert @acceptances.latest(id) == first
      end

      test "LT11 contract: a default text is told from another by its hash" do
        id = account([])
        first = acceptance(id, nil)
        other = acceptance(id, nil, Map.merge(later(), %{hash: "other"}))

        assert @acceptances.add(first) == :ok
        assert @acceptances.add(acceptance(id, nil, later())) == :ok
        assert @acceptances.latest(id) == first

        assert @acceptances.add(other) == :ok
        assert @acceptances.latest(id) == other
      end

      test "LT14 contract: what a person has yet to accept is the number in force" do
        person = account([])
        platform = account(["admin"])
        assert @acceptances.pending(person, @platform) == nil

        publish(1)
        assert @acceptances.pending(person, @platform) == 1
        # AUTH21: a platform account is asked nothing
        assert @acceptances.pending(platform, @platform) == nil
        # a role that nobody configured does not make an account a platform one
        assert @acceptances.pending(account(["gone"]), @platform) == 1
        assert @acceptances.pending(Ecto.UUID.generate(), @platform) == nil

        :ok = @acceptances.add(acceptance(person, 1))
        assert @acceptances.pending(person, @platform) == nil

        publish(2)
        assert @acceptances.pending(person, @platform) == 2
      end

      test "LT18 contract: the totals leave the platform accounts apart" do
        [one, two, _three] = for _ <- 1..3, do: account([])
        platform = account(["operator"])
        publish(1)
        publish(2)
        :ok = @acceptances.add(acceptance(one, 2))
        :ok = @acceptances.add(acceptance(two, 1))
        :ok = @acceptances.add(acceptance(platform, 2))

        assert @acceptances.totals(2, @platform) == %{accepted: 1, pending: 2}
        assert @acceptances.totals(1, @platform) == %{accepted: 1, pending: 2}
      end
    end
  end
end
