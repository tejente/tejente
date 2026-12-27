defmodule Tejente.Networks.Postgres.OpenRegistrationTest do
  # OR1, OR3, OR4, OR6: the registration of the instance and its networks, as in production.
  use Tejente.Networks.Test.DataCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Networks.Memberships.Application.CreateInvitation
  alias Tejente.Networks.Networks.Application.{ChangeRegistration, OpenNetwork}
  alias Tejente.Networks.Networks.Domain.{Network, NetworkId, Registration}
  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository, as: Networks

  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoRegistrationRepository,
    as: Registrations

  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiCreditRepository, as: Credits
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias Tejente.Networks.Test.{AiSpend, RegistrationConditions}
  alias Tejente.Shared.Actor

  @moduletag :postgres

  # the real adapters but for what the web gives
  defmodule Nobody do
    def platform?(_user_id), do: false
  end

  defp deps do
    :tejente_networks
    |> Tejente.Shared.Deps.fetch(Tejente.Networks.Networks)
    |> Map.merge(%{
      registration_conditions: RegistrationConditions,
      platform_accounts: Nobody,
      ai_spend: AiSpend
    })
  end

  defp create(user, id) do
    OpenNetwork.run(
      %{
        actor: Actor.user(user, []),
        id: id,
        name: id,
        actor_id: "ana",
        member_name: "Ana",
        secret: "sk-or-v1-0123456789abcdef-wxyz",
        test: fn _ -> :ok end
      },
      deps()
    )
  end

  test "OR1 one row, with its defaults until it is saved" do
    assert Registrations.get() == %Registration{}
    :ok = Registrations.save(%Registration{open: true, max_networks: 3})
    :ok = Registrations.save(%Registration{open: true, max_networks: 4, storage_mb: 9})
    assert %Registration{open: true, max_networks: 4, storage_mb: 9} = Registrations.get()
    assert Repo.aggregate("registration", :count, prefix: "networks") == 1
  end

  test "OR3 who a network was born from stays when it is saved again" do
    id = NetworkId.new!("estudio")
    {network, _} = Network.open(id, "Estudio", "u-ana")
    :ok = Networks.save(network)
    :ok = Networks.save(%{network | name: "Otro", origin: :instance, opened_by: nil})
    assert %{name: "Otro", origin: :open, opened_by: "u-ana"} = Networks.search(id)
  end

  test "OR3 a failure while saving leaves neither the network, its administrator nor the key" do
    :ok = Registrations.save(%Registration{open: true})

    defmodule BrokenLog do
      def record(_entry), do: {:error, :broken}
    end

    input = %{
      actor: Actor.user("u-ana", []),
      id: "estudio",
      name: "Estudio",
      actor_id: "ana",
      member_name: "Ana",
      secret: "sk-or-v1-0123456789abcdef-wxyz",
      test: fn _ -> :ok end
    }

    assert {:error, :broken} = OpenNetwork.run(input, Map.put(deps(), :admin_log, BrokenLog))
    assert Networks.list() == []
    assert deps().memberships.list("estudio") == []
    assert deps().ai_keys.networks() == []
  end

  defp change(changes),
    do:
      ChangeRegistration.run(
        Map.put(changes, :actor, Actor.user("root", ["networks.registration.manage"])),
        deps()
      )

  # who pays is changed from another connection once the request is under way, before it takes the lock of the count
  defmodule ChangeMeanwhile do
    def lock(key) do
      with {changes, deps} <- Process.delete(__MODULE__) do
        input =
          Map.put(
            changes,
            :actor,
            Tejente.Shared.Actor.user("root", ["networks.registration.manage"])
          )

        {:ok, _} = Task.async(fn -> ChangeRegistration.run(input, deps) end) |> Task.await()
      end

      Tejente.Networks.Memberships.Infrastructure.EctoAccountLock.lock(key)
    end

    def set(changes, deps), do: Process.put(__MODULE__, {changes, deps})
  end

  defp create_while(changes, user, extra) do
    ChangeMeanwhile.set(changes, deps())

    input =
      Map.merge(
        %{actor: Actor.user(user, []), id: user, name: user, actor_id: "ana", member_name: "Ana"},
        extra
      )

    OpenNetwork.run(input, Map.put(deps(), :account_lock, ChangeMeanwhile))
  end

  test "OR16 the mode and the amounts are kept" do
    :ok =
      Registrations.save(%Registration{
        ai_payment: :instance_credit,
        ai_credit_usd: Decimal.new("2.50")
      })

    assert %{ai_payment: :instance_credit, ai_credit_usd: usd} = Registrations.get()
    assert Decimal.equal?(usd, "2.50")

    Repo.query!("UPDATE networks.registration SET ai_payment = DEFAULT, ai_credit_usd = DEFAULT")

    assert %{ai_payment: :visitor_key, ai_credit_usd: usd} = Registrations.get()
    assert Decimal.equal?(usd, "1.00")
  end

  describe "at once" do
    setup do
      # real connections: what one transaction sees of another is what is tested
      Sandbox.mode(Repo, :auto)

      clean = fn ->
        Repo.query!("""
        TRUNCATE networks.domain_events, networks.event_deliveries, networks.admin_log, networks.roles,
          networks.invitations, networks.memberships, networks.settings, networks.ai_keys,
          networks.registration, networks.network_ai_credits, networks.networks RESTART IDENTITY CASCADE
        """)
      end

      clean.()

      on_exit(fn ->
        clean.()
        Sandbox.mode(Repo, :manual)
      end)
    end

    defp together(funs), do: funs |> Enum.map(&Task.async/1) |> Task.await_many(30_000)

    test "OR4 two networks of one person, or past the maximum: only one is created" do
      :ok = Registrations.save(%Registration{open: true, max_networks: 1})

      answers = together(for n <- 1..4, do: fn -> create("u-#{n}", "red-#{n}") end)
      assert Enum.count(answers, &match?({:ok, _}, &1)) == 1
      assert Enum.count(answers, &(&1 == {:error, :no_room})) == 3

      {:ok, _} =
        ChangeRegistration.run(
          %{actor: Actor.user("root", ["networks.registration.manage"]), max_networks: 50},
          deps()
        )

      answers = together(for n <- 1..4, do: fn -> create("u-ana", "mia-#{n}") end)
      assert Enum.count(answers, &match?({:ok, _}, &1)) == 1
      assert Enum.count(answers, &(&1 == {:error, :already_has_network})) == 3
    end

    test "OR4 OR17 born with credit, the maximum and the one per person hold at once" do
      :ok =
        Registrations.save(%Registration{
          open: true,
          max_networks: 1,
          ai_payment: :instance_credit
        })

      answers = together(for n <- 1..4, do: fn -> create("u-#{n}", "red-#{n}") end)
      assert Enum.count(answers, &match?({:ok, _}, &1)) == 1
      assert Enum.count(answers, &(&1 == {:error, :no_room})) == 3

      {:ok, _} = change(%{max_networks: 50})
      answers = together(for n <- 1..4, do: fn -> create("u-ana", "mia-#{n}") end)
      assert Enum.count(answers, &match?({:ok, _}, &1)) == 1
      assert Enum.count(answers, &(&1 == {:error, :already_has_network})) == 3

      assert length(Credits.list()) == 2
      assert deps().ai_keys.networks() == []
    end

    test "OR17 changed to credit after the key was tested: born with credit and no key" do
      :ok = Registrations.save(%Registration{open: true})

      assert {:ok, _} =
               create_while(%{ai_payment: :instance_credit}, "u-ana", %{
                 secret: "sk-or-v1-0123456789abcdef-wxyz",
                 test: fn _ -> :ok end
               })

      assert [%{network_id: "u-ana"}] = Credits.list()
      assert deps().ai_keys.networks() == []
      assert [%{origin: :open}] = Networks.list()
    end

    test "OR17 the credit is the one there is when the network is stored" do
      :ok = Registrations.save(%Registration{open: true, ai_payment: :instance_credit})

      assert {:ok, _} = create_while(%{ai_credit_usd: Decimal.new("2.50")}, "u-ana", %{})
      assert [%{credit_usd: usd}] = Credits.list()
      assert Decimal.equal?(usd, "2.50")
    end

    test "OR17 changed to the key of the visitor with none tested: nothing is created" do
      :ok = Registrations.save(%Registration{open: true, ai_payment: :instance_credit})

      assert {:error, :key_required} = create_while(%{ai_payment: :visitor_key}, "u-ana", %{})
      assert Networks.list() == []
      assert Credits.list() == []
      assert deps().memberships.list("u-ana") == []
    end

    test "OR6 the invitations of a day are not passed by asking at once" do
      :ok = Registrations.save(%Registration{open: true, invitations_per_day: 2})
      {:ok, _} = create("u-ana", "estudio")

      answers =
        together(
          for n <- 1..5 do
            fn ->
              CreateInvitation.run(
                %{
                  actor: Actor.user("u-ana", []),
                  network: "estudio",
                  email: "p#{n}@example.com",
                  actor_id: "p#{n}",
                  kind: :person,
                  roles: ["role:member"]
                },
                deps()
              )
            end
          end
        )

      assert Enum.count(answers, &match?({:ok, _}, &1)) == 2
      assert Enum.count(answers, &(&1 == {:error, {:invitation_limit, 2}})) == 3
    end
  end
end
