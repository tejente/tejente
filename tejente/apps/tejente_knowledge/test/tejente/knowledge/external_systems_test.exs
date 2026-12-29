defmodule Tejente.Knowledge.ExternalSystemsTest do
  # External systems of a network (XS1-XS12, ADR-141): the rules of the use cases, on the in-memory adapters.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.ExternalSystems.Application.{
    Change,
    ConfirmPin,
    Disable,
    Enable,
    Get,
    Register,
    RequestPin,
    RunTest
  }

  alias Tejente.Knowledge.ExternalSystems.Application.List, as: Listing

  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Administrators, Env, Sender}
  alias Tejente.Shared.Actor

  @url "https://hooks.example.com/in?key=s3cr3t-in-url"
  @other "https://other.example.com/in"

  setup do
    world = Fixture.setup()
    Administrators.add(world.env, "u-marta", "marta", "marta@example.com")
    Administrators.add(world.env, "u-ana", "ana", "ana@example.com")
    Map.put(world, :marta, Actor.user("u-marta", []))
  end

  defp register(d, actor, extra) do
    cmd = Map.merge(%{name: "n8n", url: @url, areas: :all, ip: "10.0.0.1", mail?: true}, extra)
    Register.run(d, actor, cmd)
  end

  defp registered(d, actor, extra \\ %{}) do
    {:ok, result} = register(d, actor, extra)
    result
  end

  # registered, PIN confirmed and the test answered 200
  defp active(d, actor, extra \\ %{}) do
    result = registered(d, actor, extra)
    {:ok, _} = confirm(d, actor, result)
    result.system.id
  end

  defp confirm(d, actor, %{system: system, delivery: delivery}),
    do: ConfirmPin.run(d, actor, %{id: system.id, pin: delivery.pin})

  defp system(d, actor, id) do
    {:ok, %{system: system}} = Get.run(d, actor, %{id: id})
    system
  end

  defp history(d, actor, id) do
    {:ok, %{history: history}} = Get.run(d, actor, %{id: id})
    history
  end

  defp state(d, actor, id), do: ExternalSystem.state(system(d, actor, id))

  defp change(d, actor, id, fields),
    do: Change.run(d, actor, Map.merge(%{id: id, ip: "10.0.0.1", mail?: true}, fields))

  defp code({:error, %DomainError{code: code}}), do: code

  defp wrong(pin), do: if(pin == "000000", do: "000001", else: "000000")

  defp advance(env, seconds),
    do: Env.update(env, &%{&1 | clock: DateTime.add(&1.clock, seconds, :second)})

  describe "registering" do
    test "XS1 keeps the name, the address, the areas, who registered it and when, as pending",
         %{d: d, marta: marta} do
      %{system: system} = registered(d, marta, %{areas: ["projects"]})

      assert ExternalSystem.state(system) == :pending
      assert system.name == "n8n"
      assert system.draft.url == @url
      assert system.draft.areas == ["projects"]
      assert system.created_by == "marta"
      assert system.created_at == ~U[2026-12-10 10:00:00.000Z]
      assert [%{action: :registered, actor: "marta"}] = history(d, marta, system.id)
    end

    test "XS1 refuses a name already used in the network, whatever its case", %{
      d: d,
      marta: marta
    } do
      registered(d, marta)
      assert code(register(d, marta, %{name: "N8N", url: @other})) == :name_taken
    end

    test "XS1 refuses an empty name, an unknown area and an empty list of areas",
         %{d: d, marta: marta} do
      assert code(register(d, marta, %{name: "  "})) == :invalid_input
      assert code(register(d, marta, %{areas: ["nowhere"]})) == :area_not_found
      assert code(register(d, marta, %{areas: []})) == :invalid_input
    end

    test "XS1 refuses what is not an http address, and one with a user or a space",
         %{d: d, marta: marta} do
      for url <- [
            "ftp://x.example.com",
            "https://user:pw@x.example.com",
            "https://x.example.com/a b",
            "https://x.example.com/\r\nX: 1",
            "https://",
            "nonsense"
          ] do
        assert code(register(d, marta, %{url: url})) == :invalid_input, url
      end
    end

    test "XS9 refuses an http address the sender does not accept, before any PIN",
         %{d: d, marta: marta} do
      assert code(register(d, marta, %{url: "http://hooks.example.com"})) == :insecure_address
      assert {:ok, []} = Listing.run(d, marta)
    end

    test "XS1 holds at most 20 systems by network", %{d: d, marta: marta, env: env} do
      for n <- 1..20 do
        advance(env, 3600)
        registered(d, marta, %{name: "s#{n}"})
      end

      advance(env, 3600)
      assert code(register(d, marta, %{name: "s21"})) == :limit_reached
    end

    test "XS3 hands over the signing secret once and a PIN for the address of the administrator",
         %{d: d, marta: marta} do
      %{secret: secret, delivery: delivery, system: system} = registered(d, marta)

      assert "whsec_" <> encoded = secret.()
      assert byte_size(Base.decode64!(encoded)) == 32
      assert delivery.to == "marta@example.com"
      assert delivery.system_name == "n8n"
      assert delivery.host == "hooks.example.com"
      assert delivery.pin =~ ~r/^\d{6}$/
      assert system.draft.secret == nil

      {:ok, [listed]} = Listing.run(d, marta)
      assert listed.draft.secret == nil
      assert system(d, marta, system.id).draft.secret == nil
    end

    test "XS3 registers nothing without mail", %{d: d, marta: marta} do
      assert code(register(d, marta, %{mail?: false})) == :mail_unavailable
      assert {:ok, []} = Listing.run(d, marta)
    end

    test "XS11 prints neither the secret, the PIN nor the address", %{d: d, marta: marta} do
      result = registered(d, marta)
      printed = inspect(result, limit: :infinity, printable_limit: :infinity)

      refute printed =~ result.secret.()
      refute printed =~ result.delivery.pin
      refute printed =~ "s3cr3t-in-url"
    end
  end

  describe "the PIN and the test" do
    test "XS4 nothing leaves before the PIN is right", %{d: d, marta: marta, env: env} do
      result = registered(d, marta)

      assert code(RunTest.run(d, marta, %{id: result.system.id})) == :invalid_transition

      assert code(
               ConfirmPin.run(d, marta, %{id: result.system.id, pin: wrong(result.delivery.pin)})
             ) == :invalid_pin

      assert Sender.sent(env) == []
    end

    test "XS5 the right PIN and a 200 make it active, with a signed test with no data of the network",
         %{d: d, marta: marta, env: env} do
      result = registered(d, marta)

      assert {:ok, %{system: system, outcome: %{result: :ok, status: 200}}} =
               confirm(d, marta, result)

      assert ExternalSystem.state(system) == :active
      assert [message] = Sender.sent(env)
      assert message.url == @url
      assert message.secret == result.secret.()

      assert %{"type" => "test", "id" => id, "timestamp" => _} = body = JSON.decode!(message.body)
      assert id == message.id
      assert Map.keys(body) |> Enum.sort() == ["id", "timestamp", "type"]

      assert Enum.map(history(d, marta, system.id), & &1.action) == [:confirmed, :registered]
    end

    for {name, answer, expected} <- [
          {"204", {:ok, 204}, {:status, 204}},
          {"302", {:ok, 302}, {:status, 302}},
          {"500", {:ok, 500}, {:status, 500}},
          {"a timeout", {:error, :timeout}, {:timeout, nil}},
          {"a certificate", {:error, :certificate}, {:certificate, nil}},
          {"a refused address", {:error, :refused_address}, {:refused_address, nil}},
          {"no answer", {:error, :unreachable}, {:unreachable, nil}}
        ] do
      test "XS5 #{name} leaves it pending with its reason", %{d: d, marta: marta, env: env} do
        Sender.answer(env, unquote(Macro.escape(answer)))
        result = registered(d, marta)
        {result_code, status} = unquote(Macro.escape(expected))

        assert {:ok, %{outcome: %{result: ^result_code, status: ^status}}} =
                 confirm(d, marta, result)

        system = system(d, marta, result.system.id)
        assert ExternalSystem.state(system) == :pending
        assert %{result: ^result_code, status: ^status} = system.last_test
      end
    end

    test "XS5 the test is repeated with no other PIN while the address is the same",
         %{d: d, marta: marta, env: env} do
      Sender.answer(env, {:ok, 500})
      result = registered(d, marta)
      {:ok, _} = confirm(d, marta, result)

      Sender.answer(env, {:ok, 200})

      assert {:ok, %{outcome: %{result: :ok}}} =
               RunTest.run(d, marta, %{id: result.system.id})

      assert state(d, marta, result.system.id) == :active
    end

    test "XS4 a PIN is good once", %{d: d, marta: marta, env: env} do
      Sender.answer(env, {:ok, 500})
      result = registered(d, marta)
      {:ok, _} = confirm(d, marta, result)

      assert code(confirm(d, marta, result)) == :invalid_transition
    end

    test "XS4 a PIN expires after 10 minutes", %{d: d, marta: marta, env: env} do
      result = registered(d, marta)
      advance(env, 601)

      assert code(confirm(d, marta, result)) == :invalid_pin
      assert state(d, marta, result.system.id) == :pending
      assert Sender.sent(env) == []
    end

    test "XS4 the fifth wrong PIN ends it", %{d: d, marta: marta, env: env} do
      result = registered(d, marta)
      bad = %{id: result.system.id, pin: wrong(result.delivery.pin)}

      for _ <- 1..5, do: assert(code(ConfirmPin.run(d, marta, bad)) == :invalid_pin)
      assert code(confirm(d, marta, result)) == :invalid_pin
      assert state(d, marta, result.system.id) == :pending
      assert Sender.sent(env) == []
    end

    test "XS4 only the administrator it was sent to can use a PIN", %{
      d: d,
      marta: marta,
      env: env
    } do
      result = registered(d, marta)

      assert code(confirm(d, Actor.user("u-ana", []), result)) == :invalid_pin
      assert Sender.sent(env) == []
    end

    test "XS4 gives 3 PINs per address and hour", %{d: d, marta: marta, env: env} do
      %{system: system} = registered(d, marta)
      ask = fn ip -> RequestPin.run(d, marta, %{id: system.id, ip: ip, mail?: true}) end

      assert {:ok, _} = ask.("10.0.0.2")
      assert {:ok, _} = ask.("10.0.0.3")
      assert code(ask.("10.0.0.4")) == :rate_limited

      advance(env, 3601)
      assert {:ok, _} = ask.("10.0.0.4")
    end

    test "XS4 gives 10 PINs per system and day", %{d: d, marta: marta, env: env} do
      %{system: system} = registered(d, marta)

      ask = fn n ->
        advance(env, 1201)
        RequestPin.run(d, marta, %{id: system.id, ip: "10.0.1.#{n}", mail?: true})
      end

      for n <- 1..9, do: assert({:ok, _} = ask.(n))
      assert code(ask.(10)) == :rate_limited
    end

    test "XS4 a new PIN leaves the old one unusable", %{d: d, marta: marta} do
      result = registered(d, marta)

      {:ok, %{delivery: delivery}} =
        RequestPin.run(d, marta, %{id: result.system.id, ip: "10.0.0.2", mail?: true})

      if delivery.pin != result.delivery.pin,
        do: assert(code(confirm(d, marta, result)) == :invalid_pin)

      assert {:ok, _} = confirm(d, marta, %{result | delivery: delivery})
    end

    test "XS5 allows 10 tests per system and hour", %{d: d, marta: marta, env: env} do
      Sender.answer(env, {:ok, 500})
      result = registered(d, marta)
      {:ok, _} = confirm(d, marta, result)
      again = fn -> RunTest.run(d, marta, %{id: result.system.id}) end

      for _ <- 1..9, do: assert({:ok, _} = again.())
      assert code(again.()) == :rate_limited
      assert length(Sender.sent(env)) == 10

      advance(env, 3601)
      assert {:ok, _} = again.()
    end

    test "XS6 does not activate if the address changed while the test was out",
         %{d: d, marta: marta, env: env} do
      result = registered(d, marta)
      id = result.system.id

      Sender.on_send(env, fn -> {:ok, _} = change(d, marta, id, %{url: @other}) end)

      assert {:ok, %{outcome: %{result: :changed}}} = confirm(d, marta, result)
      assert state(d, marta, id) == :pending
    end

    test "XS6 does not activate if it was disabled while the test was out", %{
      d: d,
      marta: marta,
      env: env
    } do
      result = registered(d, marta)
      id = result.system.id
      Sender.on_send(env, fn -> {:ok, _} = Disable.run(d, marta, %{id: id}) end)

      assert {:ok, %{outcome: %{result: :changed}}} = confirm(d, marta, result)
      assert state(d, marta, id) == :disabled
    end

    test "XS6 does not activate if who tests stopped being administrator meanwhile",
         %{d: d, marta: marta, env: env} do
      result = registered(d, marta)
      Sender.on_send(env, fn -> Administrators.remove(env, "u-marta") end)

      assert code(confirm(d, marta, result)) == :forbidden
      assert state(d, Actor.user("u-ana", []), result.system.id) == :pending
    end

    test "XS6 sends the test with no transaction open", %{d: d, marta: marta, env: env} do
      result = registered(d, marta)
      # would wait for ever on the lock of the systems if the test were sent while holding it
      Sender.on_send(env, fn ->
        Task.async(fn -> d.uow.in_area(d.scope, "_external_systems", fn _ -> :ok end) end)
        |> Task.await(1000)
      end)

      assert {:ok, %{outcome: %{result: :ok}}} = confirm(d, marta, result)
    end

    test "XS4 the same PIN used twice at once confirms once", %{d: d, marta: marta, env: env} do
      result = registered(d, marta)

      answers =
        [1, 2]
        |> Enum.map(fn _ -> Task.async(fn -> confirm(d, marta, result) end) end)
        |> Task.await_many()

      assert Enum.count(answers, &match?({:ok, _}, &1)) == 1
      assert length(Sender.sent(env)) == 1
    end
  end

  describe "changes" do
    test "XS7 another address asks for PIN and test, and the previous one goes on until then",
         %{d: d, marta: marta, env: env} do
      id = active(d, marta)

      assert {:ok, %{delivery: delivery, secret: nil}} = change(d, marta, id, %{url: @other})
      system = system(d, marta, id)
      assert ExternalSystem.state(system) == :pending
      assert ExternalSystem.in_use(system).url == @url
      assert system.draft.url == @other
      assert delivery.host == "other.example.com"

      assert {:ok, %{system: system}} = ConfirmPin.run(d, marta, %{id: id, pin: delivery.pin})
      assert ExternalSystem.state(system) == :active
      assert ExternalSystem.in_use(system).url == @other
      assert List.last(Sender.sent(env)).url == @other
    end

    test "XS7 a new PIN for another address does not take the old PIN", %{
      d: d,
      marta: marta,
      env: env
    } do
      result = registered(d, marta)
      {:ok, %{delivery: delivery}} = change(d, marta, result.system.id, %{url: @other})

      if delivery.pin != result.delivery.pin,
        do: assert(code(confirm(d, marta, result)) == :invalid_pin)

      assert Sender.sent(env) == []
    end

    test "XS7 a new secret is shown once and asks for a PIN", %{d: d, marta: marta, env: env} do
      %{secret: first} = result = registered(d, marta)
      {:ok, _} = confirm(d, marta, result)
      id = result.system.id

      assert {:ok, %{secret: secret, delivery: delivery}} =
               change(d, marta, id, %{new_secret?: true})

      assert secret.() != first.()
      assert state(d, marta, id) == :pending

      {:ok, _} = ConfirmPin.run(d, marta, %{id: id, pin: delivery.pin})
      assert List.last(Sender.sent(env)).secret == secret.()
    end

    test "XS7 wider areas ask for a PIN and count only once confirmed", %{d: d, marta: marta} do
      id = active(d, marta, %{areas: ["projects"]})

      assert {:ok, %{delivery: %{}}} =
               change(d, marta, id, %{areas: ["projects", "regulations"]})

      system = system(d, marta, id)
      assert ExternalSystem.state(system) == :pending
      assert ExternalSystem.in_use(system).areas == ["projects"]
    end

    test "XS7 from a list to all areas is wider", %{d: d, marta: marta} do
      id = active(d, marta, %{areas: ["projects"]})
      assert {:ok, %{delivery: %{}}} = change(d, marta, id, %{areas: :all})
    end

    test "XS7 a name and narrower areas do not ask for anything", %{d: d, marta: marta} do
      id = active(d, marta)

      assert {:ok, %{delivery: nil, secret: nil, system: system}} =
               change(d, marta, id, %{name: "n8n two", areas: ["projects"]})

      assert ExternalSystem.state(system) == :active
      assert system.name == "n8n two"
      assert ExternalSystem.in_use(system).areas == ["projects"]
      assert [%{action: :changed} | _] = history(d, marta, id)
    end

    test "XS7 an area taken away leaves at once even while another waits to be confirmed",
         %{d: d, marta: marta} do
      id = active(d, marta, %{areas: ["projects"]})
      {:ok, _} = change(d, marta, id, %{areas: ["regulations"]})

      assert ExternalSystem.in_use(system(d, marta, id)).areas == []
    end

    test "XS7 going back to the confirmed values leaves it active", %{d: d, marta: marta} do
      id = active(d, marta)
      {:ok, _} = change(d, marta, id, %{url: @other})
      {:ok, %{delivery: nil}} = change(d, marta, id, %{url: @url})

      assert state(d, marta, id) == :active
    end

    test "XS7 nothing changed writes no history", %{d: d, marta: marta} do
      id = active(d, marta)
      {:ok, %{delivery: nil}} = change(d, marta, id, %{url: @url, name: "n8n", areas: :all})

      assert length(history(d, marta, id)) == 2
    end

    test "XS7 disabling asks for nothing and enabling asks for the test", %{
      d: d,
      marta: marta,
      env: env
    } do
      id = active(d, marta)

      assert {:ok, %{system: system}} = Disable.run(d, marta, %{id: id})
      assert ExternalSystem.state(system) == :disabled
      assert ExternalSystem.in_use(system) == nil

      Sender.answer(env, {:ok, 500})

      assert {:ok, %{system: system, outcome: %{result: :status}}} =
               Enable.run(d, marta, %{id: id})

      assert ExternalSystem.state(system) == :pending
      assert ExternalSystem.in_use(system) == nil

      Sender.answer(env, {:ok, 200})
      assert {:ok, %{system: system}} = RunTest.run(d, marta, %{id: id})
      assert ExternalSystem.state(system) == :active

      assert Enum.map(history(d, marta, id), & &1.action) ==
               [:confirmed, :enabled, :disabled, :confirmed, :registered]
    end

    test "XS7 enabling one whose address was never confirmed still asks for the PIN",
         %{d: d, marta: marta, env: env} do
      %{system: system} = registered(d, marta)
      {:ok, _} = Disable.run(d, marta, %{id: system.id})

      assert {:ok, %{outcome: nil, system: system}} = Enable.run(d, marta, %{id: system.id})
      assert ExternalSystem.state(system) == :pending
      assert Sender.sent(env) == []
    end

    test "XS7 changing a disabled one mails no PIN; enabled, it still asks for one",
         %{d: d, marta: marta} do
      id = active(d, marta)
      {:ok, _} = Disable.run(d, marta, %{id: id})

      assert {:ok, %{delivery: nil}} = change(d, marta, id, %{url: @other})

      assert {:ok, %{outcome: nil}} = Enable.run(d, marta, %{id: id})

      assert {:ok, %{delivery: %{pin: _}}} =
               RequestPin.run(d, marta, %{id: id, ip: nil, mail?: true})
    end

    # as the store gives them after a restart with another :event_secret_key
    defp unreadable(d, id) do
      d.uow.in_area(d.scope, "_external_systems", fn tx ->
        system = d.external_systems.get(tx, id)
        gone = fn endpoint -> endpoint && %{endpoint | url: nil, secret: nil} end
        lost = %{system | confirmed: gone.(system.confirmed), draft: gone.(system.draft)}
        :ok = d.external_systems.update(tx, lost)
        lost
      end)
    end

    test "XS11 renaming one that cannot be read makes no new secret and leaves what waits",
         %{d: d, marta: marta} do
      %{system: %{id: id}} = registered(d, marta)
      lost = unreadable(d, id)

      assert {:ok, %{secret: nil, delivery: nil}} = change(d, marta, id, %{name: "other"})

      assert %{name: "other", draft: draft, confirmed: nil} = system(d, marta, id)
      assert draft == lost.draft
    end

    test "XS11 areas and a new secret of one that cannot be read ask for the address",
         %{d: d, marta: marta} do
      id = active(d, marta)
      unreadable(d, id)

      assert code(change(d, marta, id, %{areas: ["projects"]})) == :unreadable
      assert code(change(d, marta, id, %{new_secret?: true})) == :unreadable

      assert {:ok, %{secret: secret, delivery: %{pin: _}}} =
               change(d, marta, id, %{url: @other, new_secret?: true})

      assert is_function(secret, 0)
    end

    test "XS11 one that cannot be read is not enabled: there is nothing to test",
         %{d: d, marta: marta} do
      id = active(d, marta)
      {:ok, _} = Disable.run(d, marta, %{id: id})
      unreadable(d, id)

      assert code(Enable.run(d, marta, %{id: id})) == :unreadable
      assert state(d, marta, id) == :disabled
    end

    test "XS4 says whether a PIN is waiting for who looks", %{d: d, marta: marta, env: env} do
      %{system: %{id: id}} = registered(d, marta)
      waiting = fn actor -> elem(Get.run(d, actor, %{id: id}), 1).pin_waiting? end

      assert waiting.(marta)
      refute waiting.(Actor.user("u-ana", []))

      advance(env, 601)
      refute waiting.(marta)
    end

    test "XS10 the history holds no address, secret or PIN", %{d: d, marta: marta} do
      result = registered(d, marta)
      {:ok, _} = confirm(d, marta, result)

      printed = inspect(history(d, marta, result.system.id), limit: :infinity)

      refute printed =~ "example.com"
      refute printed =~ result.secret.()
      refute printed =~ result.delivery.pin
    end
  end

  describe "who may" do
    setup %{d: d, marta: marta} do
      %{id: active(d, marta)}
    end

    defp every_use_case(d, actor, id) do
      [
        Listing.run(d, actor),
        Get.run(d, actor, %{id: id}),
        register(d, actor, %{name: "x", url: @other}),
        change(d, actor, id, %{name: "y"}),
        RequestPin.run(d, actor, %{id: id, ip: nil, mail?: true}),
        ConfirmPin.run(d, actor, %{id: id, pin: "000000"}),
        RunTest.run(d, actor, %{id: id}),
        Disable.run(d, actor, %{id: id}),
        Enable.run(d, actor, %{id: id})
      ]
    end

    test "XS2 a member who is not an administrator can do nothing", %{d: d, id: id} do
      for answer <- every_use_case(d, Actor.user("u-pedro", []), id),
          do: assert(code(answer) == :forbidden)
    end

    test "XS2 who stopped being administrator can do nothing", %{
      d: d,
      id: id,
      marta: marta,
      env: env
    } do
      Administrators.remove(env, "u-marta")
      for answer <- every_use_case(d, marta, id), do: assert(code(answer) == :forbidden)
    end

    test "XS2 an agent key is refused whatever its permissions, even one of an administrator",
         %{d: d, id: id} do
      permissions = Tejente.Knowledge.Shared.Application.Permissions.permissions()
      key = %Actor{kind: :agent, id: "u-marta", permissions: permissions}

      for answer <- every_use_case(d, key, id), do: assert(code(answer) == :forbidden)
    end

    test "XS12 a system of a network is not seen from another", %{d: d, env: env, id: id} do
      Env.add_network(env, "other", %{areas: Fixture.areas(), actors: Fixture.actors()})
      other = %{d | scope: %{d.scope | network_id: "other"}}
      marta = Actor.user("u-marta", [])

      assert {:ok, []} = Listing.run(other, marta)
      assert code(Get.run(other, marta, %{id: id})) == :not_found
      assert code(Disable.run(other, marta, %{id: id})) == :not_found
    end
  end
end
