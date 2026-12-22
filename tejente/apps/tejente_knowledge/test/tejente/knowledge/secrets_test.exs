defmodule Tejente.Knowledge.SecretsTest do
  # One-time secrets (OS1-OS12, ADR-103): the rules of the use cases, on the in-memory adapters.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Secrets.Application.{
    AuditLog,
    Cancel,
    Create,
    ExpireSecrets,
    ListSecrets,
    Open,
    RequestPin,
    Reveal
  }

  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Env

  @iv :binary.copy(<<1>>, 12)
  @ciphertext :binary.copy(<<2>>, 40)

  setup do
    actors =
      Enum.map(Fixture.actors(), fn
        %{id: "marta"} = a -> Map.put(a, :admin, true)
        a -> a
      end)

    Fixture.setup(actors: actors)
  end

  defp create(d, actor \\ "ana", extra \\ %{}) do
    cmd =
      Map.merge(
        %{
          subject: "Wifi of the site office",
          ciphertext: @ciphertext,
          iv: @iv,
          ttl_seconds: nil,
          recipient_email: nil,
          mail?: false,
          owner_user_id: "0190b0a0-0000-7000-8000-000000000001"
        },
        extra
      )

    Create.run(d, actor, cmd)
  end

  defp created(d, actor \\ "ana", extra \\ %{}) do
    {:ok, result} = create(d, actor, extra)
    result
  end

  defp mailed(d, actor \\ "ana", email \\ "guest@example.com"),
    do: created(d, actor, %{mail?: true, recipient_email: email})

  defp pin(d, token, ip \\ "10.0.0.1") do
    {:ok, %{delivery: delivery}} = RequestPin.run(d, %{token: token, ip: ip})
    delivery.pin
  end

  defp reveal(d, token, pin \\ nil), do: Reveal.run(d, %{token: token, pin: pin})

  defp code({:error, %DomainError{code: code}}), do: code

  defp wrong(pin), do: if(pin == "000000", do: "000001", else: "000000")

  defp advance(env, seconds),
    do: Env.update(env, &%{&1 | clock: DateTime.add(&1.clock, seconds, :second)})

  defp actions(d, actor \\ "marta") do
    {:ok, %{entries: entries}} = AuditLog.run(d, actor, %{limit: 100})
    entries |> Enum.map(& &1.action) |> Enum.reverse()
  end

  describe "create" do
    test "OS1 answers a random token and keeps only its hash", %{d: d} do
      %{token: token, secret_id: id} = created(d)

      assert {:ok, raw} = Base.url_decode64(token, padding: false)
      assert byte_size(raw) == 32
      stored = d.secrets.get(d.scope, id)
      assert stored.token_hash == :crypto.hash(:sha256, token)
      refute inspect(stored) =~ token
      refute created(d).token == token
    end

    test "OS2 lasts 24 hours unless told otherwise and never more than 7 days", %{d: d, env: env} do
      now = Env.get(env, & &1.clock)

      assert created(d).expires_at == DateTime.add(now, 86_400, :second)

      assert created(d, "ana", %{ttl_seconds: 604_800}).expires_at ==
               DateTime.add(now, 604_800, :second)

      for ttl <- [604_801, 0, -5, "3600"] do
        assert code(create(d, "ana", %{ttl_seconds: ttl})) == :invalid_input
      end
    end

    test "OS2 takes up to 10 KB of text and needs a subject of up to 200 characters", %{d: d} do
      assert {:ok, _} = create(d, "ana", %{ciphertext: :binary.copy(<<0>>, 10_240 + 16)})

      for extra <- [
            %{ciphertext: :binary.copy(<<0>>, 10_240 + 17)},
            %{ciphertext: :binary.copy(<<0>>, 16)},
            %{ciphertext: nil},
            %{iv: <<1, 2>>},
            %{subject: "  "},
            %{subject: String.duplicate("a", 201)},
            %{subject: nil}
          ] do
        assert code(create(d, "ana", extra)) == :invalid_input, inspect(Map.keys(extra))
      end

      assert {:ok, _} = create(d, "ana", %{subject: String.duplicate("á", 200)})
    end

    test "OS3 needs the recipient's e-mail when there is mail, and keeps none without it", %{d: d} do
      for email <- [nil, "", "not-an-address", "a b@example.com"] do
        assert code(create(d, "ana", %{mail?: true, recipient_email: email})) == :invalid_input
      end

      %{secret_id: id} = mailed(d, "ana", " Guest@Example.com ")
      assert d.secrets.get(d.scope, id).recipient_email == "guest@example.com"

      %{secret_id: id} = created(d, "ana", %{recipient_email: "guest@example.com"})
      assert d.secrets.get(d.scope, id).recipient_email == nil
    end

    test "OS3 is refused in a suspended network", %{d: d, env: env} do
      Env.update(env, &put_in(&1, [:networks, "acme", :status], :suspended))
      assert code(create(d)) == :network_suspended
    end
  end

  describe "subject" do
    test "OS2 the subject is also limited to 800 bytes, whatever its marks add up to", %{d: d} do
      # 200 graphemes, each a letter under a pile of combining marks
      piled = String.duplicate("e" <> String.duplicate("\u0301", 20), 200)
      assert String.length(piled) == 200
      assert code(create(d, "ana", %{subject: piled})) == :invalid_input

      assert {:ok, _} = create(d, "ana", %{subject: String.duplicate("\u{1F511}", 200)})
      assert {:ok, _} = create(d, "ana", %{subject: String.duplicate("ñ", 200)})
    end
  end

  describe "open and reveal" do
    test "OS4 opening shows who sent it and never consumes it", %{d: d} do
      %{token: token, secret_id: id} = created(d)

      for _ <- 1..3 do
        assert {:ok, view} = Open.run(d, %{token: token})
        assert %{secret_id: ^id, owner: "ana", pin_required: false} = view
        assert view.subject == "Wifi of the site office"
        refute Map.has_key?(view, :ciphertext)
      end

      assert {:ok, %{ciphertext: @ciphertext, iv: @iv}} = reveal(d, token)
    end

    test "OS5 is read once: the content is deleted and every dead link answers the same", %{
      d: d,
      env: env
    } do
      %{token: used, secret_id: id} = created(d)
      {:ok, _} = reveal(d, used)

      stored = d.secrets.get(d.scope, id)
      assert %{state: :collected, ciphertext: nil, iv: nil, token_hash: nil} = stored

      %{token: cancelled, secret_id: cancelled_id} = created(d)
      {:ok, _} = Cancel.run(d, "ana", %{secret_id: cancelled_id})

      %{token: expired} = created(d, "ana", %{ttl_seconds: 60})
      advance(env, 61)

      for token <- [used, cancelled, expired, "unknown", "", nil, 7] do
        assert {:error, %DomainError{code: :gone, message: "Gone"}} = Open.run(d, %{token: token})
        assert {:error, %DomainError{code: :gone, message: "Gone"}} = reveal(d, token)

        assert {:error, %DomainError{code: :gone, message: "Gone"}} =
                 RequestPin.run(d, %{token: token, ip: nil})
      end
    end

    test "OS5 a link dies when its sender leaves the network or the network is suspended", %{
      d: d,
      env: env
    } do
      %{token: token} = created(d)

      Env.update(env, &put_in(&1, [:networks, "acme", :status], :suspended))
      assert code(reveal(d, token)) == :gone
      Env.update(env, &put_in(&1, [:networks, "acme", :status], :active))

      {_, others} = Env.get(env, & &1.networks["acme"].actors) |> Map.pop("ana")
      Env.update(env, &put_in(&1, [:networks, "acme", :actors], others))
      assert code(Open.run(d, %{token: token})) == :gone
      assert code(reveal(d, token)) == :gone
    end

    test "OS6 two simultaneous reveals give the content to exactly one", %{d: d} do
      %{token: token} = created(d)

      results =
        1..10
        |> Enum.map(fn _ -> Task.async(fn -> reveal(d, token) end) end)
        |> Task.await_many()

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, %{code: :gone}}, &1)) == 9
    end
  end

  describe "PIN" do
    test "OS7 the content is not served without the right PIN", %{d: d} do
      %{token: token} = mailed(d)
      assert code(reveal(d, token)) == :invalid_pin
      assert code(reveal(d, token, "123456")) == :invalid_pin

      pin = pin(d, token)
      assert Regex.match?(~r/^\d{6}$/, pin)
      assert code(reveal(d, token, wrong(pin))) == :invalid_pin
      assert {:ok, %{ciphertext: @ciphertext}} = reveal(d, token, pin)
      assert code(reveal(d, token, pin)) == :gone
    end

    test "OS7 after 5 failures that PIN is dead, and a new one works", %{d: d} do
      %{token: token} = mailed(d)
      first = pin(d, token)

      for _ <- 1..5, do: assert(code(reveal(d, token, wrong(first))) == :invalid_pin)
      assert code(reveal(d, token, first)) == :invalid_pin

      second = pin(d, token)
      assert {:ok, _} = reveal(d, token, second)
    end

    test "OS7 a PIN lasts 10 minutes and a new one replaces it", %{d: d, env: env} do
      %{token: token} = mailed(d)
      first = pin(d, token)
      advance(env, 601)
      assert code(reveal(d, token, first)) == :invalid_pin

      second = pin(d, token)
      third = pin(d, token)
      if second != third, do: assert(code(reveal(d, token, second)) == :invalid_pin)
      assert {:ok, _} = reveal(d, token, third)
    end

    test "OS7 concurrent guesses cannot take more than 5 attempts", %{d: d} do
      %{token: token} = mailed(d)
      pin = pin(d, token)

      1..20
      |> Enum.map(fn _ -> Task.async(fn -> reveal(d, token, wrong(pin)) end) end)
      |> Task.await_many(30_000)

      assert Enum.count(actions(d), &(&1 == :pin_failed)) == 5
      assert code(reveal(d, token, pin)) == :invalid_pin
    end

    test "OS8 limits PINs per address: 3 an hour", %{d: d, env: env} do
      %{token: token} = mailed(d)
      %{token: other} = mailed(d, "marta")

      for _ <- 1..2, do: pin(d, token)
      pin(d, other)
      assert code(RequestPin.run(d, %{token: other, ip: "10.0.0.2"})) == :rate_limited

      advance(env, 3601)

      assert {:ok, %{delivery: %{to: "guest@example.com"}}} =
               RequestPin.run(d, %{token: other, ip: "10.0.0.2"})
    end

    test "OS8 limits PINs per IP: 10 an hour", %{d: d} do
      for n <- 1..10, do: pin(d, mailed(d, "ana", "g#{n}@example.com").token, "10.9.9.9")

      %{token: token} = mailed(d, "ana", "last@example.com")
      assert code(RequestPin.run(d, %{token: token, ip: "10.9.9.9"})) == :rate_limited
      assert {:ok, _} = RequestPin.run(d, %{token: token, ip: "10.9.9.8"})
    end

    test "OS8 limits PINs per secret: 10 in its whole life", %{d: d, env: env} do
      %{token: token} = mailed(d, "ana")

      for _ <- 1..10 do
        pin(d, token)
        advance(env, 1300)
      end

      assert code(RequestPin.run(d, %{token: token, ip: nil})) == :rate_limited
    end

    test "OS8 a secret sent without mail has no PIN to ask for", %{d: d} do
      %{token: token} = created(d)
      assert code(RequestPin.run(d, %{token: token, ip: nil})) == :invalid_input
    end
  end

  describe "the sender and the sweep" do
    test "OS9 lists only the sender's secrets, with their state and no content", %{d: d, env: env} do
      %{secret_id: collected, token: token} = created(d)
      {:ok, _} = reveal(d, token)
      %{secret_id: cancelled} = created(d)
      {:ok, _} = Cancel.run(d, "ana", %{secret_id: cancelled})
      %{secret_id: expired} = created(d, "ana", %{ttl_seconds: 60})
      %{secret_id: pending} = mailed(d)
      created(d, "marta")
      advance(env, 120)

      {:ok, list} = ListSecrets.run(d, "ana")

      assert Enum.map(list, &{&1.id, &1.state}) == [
               {pending, :pending},
               {expired, :expired},
               {cancelled, :cancelled},
               {collected, :collected}
             ]

      for item <- list,
          key <- [:ciphertext, :iv, :token_hash],
          do: refute(Map.has_key?(item, key))
    end

    test "OS9 only its sender cancels a pending secret", %{d: d} do
      %{secret_id: id, token: token} = created(d)

      assert code(Cancel.run(d, "marta", %{secret_id: id})) == :not_found
      assert code(Cancel.run(d, "ana", %{secret_id: "secret_nope"})) == :not_found
      assert {:ok, _} = Cancel.run(d, "ana", %{secret_id: id})
      assert code(Cancel.run(d, "ana", %{secret_id: id})) == :invalid_transition
      assert code(reveal(d, token)) == :gone
      assert %{ciphertext: nil, token_hash: nil} = d.secrets.get(d.scope, id)
    end

    test "OS10 the periodic job destroys what expired", %{d: d, env: env} do
      %{secret_id: old} = created(d, "ana", %{ttl_seconds: 60})
      %{secret_id: alive} = created(d)
      advance(env, 61)

      assert {:ok, %{expired: [^old]}} = ExpireSecrets.run(d)

      assert %{state: :expired, ciphertext: nil, iv: nil, token_hash: nil} =
               d.secrets.get(d.scope, old)

      assert d.secrets.get(d.scope, alive).state == :pending
      assert {:ok, %{expired: []}} = ExpireSecrets.run(d)
    end
  end

  describe "audit" do
    test "OS11 records every step with who, how, to whom and about what, and never content", %{
      d: d,
      env: env
    } do
      %{token: token, secret_id: id} = mailed(d)
      advance(env, 1)
      {:ok, _} = Open.run(d, %{token: token})
      pin = pin(d, token)
      advance(env, 1)
      reveal(d, token, wrong(pin))
      advance(env, 1)
      {:ok, _} = reveal(d, token, pin)
      advance(env, 1)
      %{secret_id: cancelled} = created(d)
      advance(env, 1)
      {:ok, _} = Cancel.run(d, "ana", %{secret_id: cancelled})
      advance(env, 1)
      created(d, "ana", %{ttl_seconds: 60})
      advance(env, 61)
      {:ok, _} = ExpireSecrets.run(d)

      assert actions(d) ==
               [
                 :created,
                 :opened,
                 :pin_failed,
                 :collected,
                 :created,
                 :cancelled,
                 :created,
                 :expired
               ]

      {:ok, %{entries: entries}} = AuditLog.run(d, "ana", %{limit: 100})
      mine = Enum.filter(entries, &(&1.secret_id == id))

      for entry <- mine do
        assert entry.owner == "ana"
        assert entry.channel == "web"
        assert entry.recipient_email == "guest@example.com"
        assert entry.subject == "Wifi of the site office"
        assert %DateTime{} = entry.at
      end

      assert Enum.map(Enum.reverse(mine), & &1.actor) == ["ana", nil, nil, nil]
      text = inspect(entries, limit: :infinity)
      refute text =~ token
      refute text =~ pin
      refute text =~ inspect(@ciphertext)
    end

    test "OS12 each person sees their own, the network admin all, another network nothing", %{
      d: d,
      env: env
    } do
      created(d, "ana")
      created(d, "pedro")

      owners = fn actor ->
        {:ok, %{entries: entries}} = AuditLog.run(d, actor)
        entries |> Enum.map(& &1.owner) |> Enum.sort()
      end

      assert owners.("ana") == ["ana"]
      assert owners.("pedro") == ["pedro"]
      assert owners.("rosa") == []
      assert owners.("marta") == ["ana", "pedro"]

      Env.add_network(env, "globex", %{areas: [], actors: Fixture.actors()})
      other = %{d | scope: Tejente.Knowledge.Shared.Domain.Scope.new("globex", env)}
      assert {:ok, %{entries: [], total: 0}} = AuditLog.run(other, "marta")
      assert {:ok, []} = ListSecrets.run(other, "ana")
    end

    test "OS12 every line is reached page by page, with the same visibility on each", %{d: d} do
      # one instant for all of them: the cursor tells them apart by id
      %{token: mine} = created(d, "ana")
      %{token: other} = created(d, "pedro")
      for _ <- 1..7, do: {:ok, _} = Open.run(d, %{token: mine})
      for _ <- 1..7, do: {:ok, _} = Open.run(d, %{token: other})

      walk = fn walk, actor, cursor, seen ->
        {:ok, page} = AuditLog.run(d, actor, %{limit: 3, cursor: cursor})
        assert length(page.entries) <= 3
        seen = seen ++ page.entries

        if page.next_cursor,
          do: walk.(walk, actor, page.next_cursor, seen),
          else: {seen, page.total}
      end

      for {actor, owners, total} <- [{"ana", ["ana"], 8}, {"marta", ["ana", "pedro"], 16}] do
        {seen, ^total} = walk.(walk, actor, nil, [])
        assert length(seen) == total
        assert seen |> Enum.map(& &1.id) |> Enum.uniq() |> length() == total
        assert seen |> Enum.map(& &1.owner) |> Enum.uniq() |> Enum.sort() == owners
        assert Enum.count(seen, &(&1.action == :created)) == length(owners)
      end

      assert code(AuditLog.run(d, "ana", %{cursor: "nonsense"})) == :invalid_cursor
      assert code(AuditLog.run(d, "ana", %{limit: 101})) == :invalid_input
    end

    test "OS11 an opened link is recorded at most 50 times", %{d: d} do
      %{token: token} = created(d)
      for _ <- 1..60, do: {:ok, _} = Open.run(d, %{token: token})
      assert Enum.count(actions(d), &(&1 == :opened)) == 50
    end
  end
end
