defmodule Tejente.Networks.AiPaymentTest do
  # OR16-OR18: who pays the AI of the networks born from open registration, and the cap that closes it.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Networks.Application.{
    ChangeRegistration,
    CheckRegistration,
    GetRegistration,
    OpenNetwork
  }

  alias Tejente.Networks.Settings.Application.{GetNetworkAiKey, LoadNetworkAiKey}
  alias Tejente.Networks.Test.{AiSpend, Deps, FixedClock}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.registration.manage))
  @secret "sk-or-v1-0123456789abcdef-wxyz"
  @credit %{ai_payment: :instance_credit}

  defp change(deps, changes, actor \\ @instance),
    do: ChangeRegistration.run(Map.put(changes, :actor, actor), deps)

  defp opened(changes \\ %{}) do
    deps = Deps.networks()
    {:ok, _} = change(deps, Map.put(changes, :open, true))
    deps
  end

  defp read(deps) do
    {:ok, view} = GetRegistration.run(%{actor: @instance}, deps)
    view
  end

  defp input(user, extra),
    do:
      Map.merge(
        %{
          actor: Actor.user(user, []),
          id: "red-" <> user,
          name: "Red",
          actor_id: "ana",
          member_name: "Ana"
        },
        extra
      )

  # what the web sends with a key, and with none
  defp with_key(deps, user, test \\ fn _ -> :ok end),
    do: OpenNetwork.run(input(user, %{secret: @secret, test: test}), deps)

  defp without_key(deps, user), do: OpenNetwork.run(input(user, %{}), deps)

  defp credit(deps, user), do: deps.ai_credits.get("red-" <> user)

  defp amount(deps, user), do: Decimal.to_string(credit(deps, user).credit_usd)

  defp nothing!(deps) do
    assert deps.repository.list() == []
    assert deps.ai_keys.networks() == []
    assert deps.ai_credits.list() == []
  end

  describe "the setting" do
    test "OR16 the visitor pays until the instance says otherwise, with a credit of 1.00" do
      assert %{ai_payment: :visitor_key, ai_credit_usd: usd} = read(Deps.networks())
      assert Decimal.equal?(usd, "1.00")
    end

    test "OR16 only the instance account changes the mode, the credit and the cap" do
      deps = Deps.networks()

      for actor <- [Actor.user("u-ana", []), Actor.user("op", ["ops.outbox.manage"])],
          changes <- [@credit, %{ai_credit_usd: 2}, %{ai_monthly_cap_usd: 2}] do
        assert {:error, {:forbidden, "networks.registration.manage"}} =
                 change(deps, changes, actor)
      end

      assert %{ai_payment: :visitor_key} = read(deps)
    end

    test "OR16 a value out of reach, in either mode, saves nothing" do
      deps = Deps.networks()

      for mode <- [:visitor_key, :instance_credit],
          {field, value} <- [
            ai_credit_usd: 0,
            ai_credit_usd: -1,
            ai_credit_usd: "2",
            ai_credit_usd: nil,
            ai_credit_usd: 1.5,
            ai_credit_usd: Decimal.new("1.005"),
            ai_credit_usd: Decimal.new("1000.01"),
            ai_monthly_cap_usd: 0,
            ai_monthly_cap_usd: -1,
            ai_monthly_cap_usd: "5",
            ai_monthly_cap_usd: Decimal.new("5.001"),
            ai_payment: "instance_credit",
            ai_payment: :other
          ] do
        changes = Map.merge(%{ai_payment: mode, max_networks: 7}, %{field => value})
        assert {:error, {:invalid, _, ^field}} = change(deps, changes)
      end

      assert %{ai_payment: :visitor_key, max_networks: 50} = read(deps)

      assert {:ok, %{ai_credit_usd: usd}} = change(deps, %{ai_credit_usd: 1_000})
      assert Decimal.equal?(usd, "1000.00")
    end
  end

  describe "a network born with credit" do
    test "OR17 has its administrator, the demand of a key, its credit and date, and no key" do
      deps = opened(Map.merge(@credit, %{ai_credit_usd: Decimal.new("2.50"), days: 15}))
      assert {:ok, %{id: "red-u-ana"}} = without_key(deps, "u-ana")

      assert [%{user_id: "u-ana", admin: true}] = deps.memberships.list("red-u-ana")
      assert amount(deps, "u-ana") == "2.50"
      assert credit(deps, "u-ana").granted_at == FixedClock.utc_now()
      assert deps.expiries.get("red-u-ana")
      assert deps.ai_keys.networks() == []

      assert {:ok, %{required?: true, credit?: true, key: nil}} =
               GetNetworkAiKey.run(
                 %{actor: Actor.user("u-ana", []), network: "red-u-ana"},
                 deps
               )

      assert {:ok, {:credit, %{}}} =
               LoadNetworkAiKey.run(%{actor: Actor.system(), network: "red-u-ana"}, deps)

      assert [%{detail: %{"origin" => "open_registration"}}] =
               deps.admin_log.list("red-u-ana", %{limit: 50})
    end

    test "OR17 a key that is typed is neither tested nor stored" do
      deps = opened(@credit)
      assert {:ok, _} = with_key(deps, "u-ana", fn _ -> flunk("tested") end)
      assert deps.ai_keys.networks() == []
      assert credit(deps, "u-ana")
    end

    test "OR17 with the key of the visitor, no credit is stored" do
      deps = opened()
      assert {:error, {:test_failed, :no}} = with_key(deps, "u-ana", fn _ -> {:error, :no} end)
      nothing!(deps)

      assert {:ok, _} = with_key(deps, "u-ana")
      assert deps.ai_keys.networks() == ["red-u-ana"]
      assert deps.ai_credits.list() == []
    end

    test "OR17 changing the mode or the credit does not touch the networks that exist" do
      deps = opened(@credit)
      {:ok, _} = without_key(deps, "u-ana")
      before = credit(deps, "u-ana")

      {:ok, _} = change(deps, %{ai_credit_usd: 9})
      {:ok, _} = change(deps, %{ai_payment: :visitor_key})
      assert credit(deps, "u-ana") == before

      {:ok, _} = with_key(deps, "u-eva")
      {:ok, _} = change(deps, @credit)
      assert credit(deps, "u-eva") == nil
    end
  end

  describe "the mode changed meanwhile" do
    test "OR17 to the key of the visitor, with none tested: it is asked and nothing is created" do
      deps = opened()
      assert {:error, :key_required} = without_key(deps, "u-ana")
      nothing!(deps)
    end

    test "OR17 to the credit while the key was tested: born with credit, the key is not stored" do
      for answer <- [:ok, {:error, :no_credit}] do
        deps = opened(%{ai_payment: :visitor_key, max_networks: 50})

        test = fn _ ->
          {:ok, _} = change(deps, @credit)
          answer
        end

        user = "u-#{System.unique_integer([:positive])}"
        assert {:ok, _} = with_key(deps, user, test)
        assert credit(deps, user)
        refute ("red-" <> user) in deps.ai_keys.networks()
      end
    end
  end

  describe "the monthly cap" do
    defp capped(mode) do
      deps = opened(%{ai_payment: mode, ai_monthly_cap_usd: 10})
      AiSpend.spent(~D[2026-12-01], "10.00")
      deps
    end

    defp closed!(deps) do
      assert {:ok, :full} = CheckRegistration.run(%{}, deps)

      assert {:error, :no_room} =
               OpenNetwork.available(%{actor: Actor.user("u-ana", [])}, deps)

      assert {:error, :no_room} = without_key(deps, "u-ana")
      nothing!(deps)
    end

    test "OR18 reached with credit, it is as with no room; raising it opens it again" do
      deps = capped(:instance_credit)
      closed!(deps)
      assert %{ai_cap_reached: true} = read(deps)

      {:ok, _} = change(deps, %{ai_monthly_cap_usd: Decimal.new("10.01")})
      assert {:ok, :open} = CheckRegistration.run(%{}, deps)
      assert {:ok, _} = without_key(deps, "u-ana")
    end

    test "OR18 a new month opens it again" do
      deps = capped(:instance_credit)
      FixedClock.advance_days(31)
      assert {:ok, :open} = CheckRegistration.run(%{}, deps)
      assert {:ok, _} = without_key(deps, "u-ana")
    end

    test "OR18 a spend that cannot be read counts as reached" do
      deps = opened(@credit)
      AiSpend.unavailable()
      closed!(deps)
      assert %{ai_spent: nil, ai_left: nil, ai_cap_reached: true} = read(deps)
    end

    test "OR18 with the key of the visitor the cap changes nothing" do
      deps = capped(:visitor_key)
      assert {:ok, :open} = CheckRegistration.run(%{}, deps)
      assert {:ok, _} = with_key(deps, "u-ana")
    end

    test "OR16 the account reads the spend of the month and what is left, never below zero" do
      deps = opened(%{ai_monthly_cap_usd: 10})
      AiSpend.spent(~D[2026-12-01], "2.50")
      assert %{ai_spent: spent, ai_left: left, ai_cap_reached: false} = read(deps)
      assert Decimal.equal?(spent, "2.50")
      assert Decimal.equal?(left, "7.50")

      AiSpend.spent(~D[2026-12-01], "12")
      assert %{ai_left: none, ai_cap_reached: true} = read(deps)
      assert Decimal.equal?(none, 0)
    end
  end
end
