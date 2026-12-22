defmodule Tejente.Knowledge.SecretRequestsTest do
  # Requested secrets (OS21-OS29, ADR-104): the rules of the use cases, on the in-memory adapters.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Secrets.Application.{
    AuditLog,
    Cancel,
    ExpireSecrets,
    ListMine,
    ListRequests,
    OpenPaste,
    Paste,
    RequestPastePin,
    RequestSecret,
    RevealRequest
  }

  alias Tejente.Knowledge.Shared.Domain.{DomainError, Scope}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @user "0190b0a0-0000-7000-8000-000000000001"
  @text "correct-horse BatteryStaple 93!x"

  setup do
    actors =
      Enum.map(Fixture.actors(), fn
        %{id: "marta"} = a -> Map.put(a, :admin, true)
        a -> a
      end)

    Fixture.setup(actors: actors)
  end

  # a person on a screen of the web, and their agent with a key
  defp web(d, actor \\ "ana"), do: as(d, %{actor: actor})
  defp agent(d), do: as(d, %{actor: "ana", api_key_id: "key_1", api_key_name: "bot"})

  defp as(d, caller),
    do: %{d | scope: Scope.new(d.scope.network_id, d.scope.handle, caller)}

  defp request(d, extra \\ %{}) do
    cmd =
      Map.merge(
        %{
          subject: "Password of the site router",
          ttl_seconds: nil,
          recipient_email: nil,
          mail?: false,
          owner_user_id: @user
        },
        extra
      )

    RequestSecret.run(d, "ana", cmd)
  end

  defp requested(d, extra \\ %{}) do
    {:ok, result} = request(d, extra)
    result
  end

  defp mailed(d),
    do: requested(d, %{mail?: true, recipient_email: "Guest@Example.com"})

  defp paste(d, token, extra \\ %{}) do
    text = Map.get(extra, :text, @text)
    Paste.run(d, %{token: token, pin: extra[:pin], content: fn -> text end})
  end

  defp reveal(d, id, actor \\ "ana", user \\ @user),
    do: RevealRequest.run(web(d, actor), actor, %{secret_id: id, owner_user_id: user})

  defp pin(d, token) do
    {:ok, %{delivery: delivery}} = RequestPastePin.run(d, %{token: token, ip: "10.0.0.1"})
    delivery.pin
  end

  defp code({:error, %DomainError{code: code}}), do: code
  defp wrong(pin), do: if(pin == "000000", do: "000001", else: "000000")

  defp advance(env, seconds),
    do: Env.update(env, &%{&1 | clock: DateTime.add(&1.clock, seconds, :second)})

  defp lines(d) do
    {:ok, %{entries: entries}} = AuditLog.run(d, "marta", %{limit: 100})
    Enum.reverse(entries)
  end

  defp stored(d, id), do: OMap.get(Env.db(d.scope).secret_requests, id)

  defp vault_key(d, value), do: Env.update_net(d.scope, &Map.put(&1, :vault_key, value))
  defp suspend(d), do: Env.update_net(d.scope, &Map.put(&1, :status, :suspended))

  describe "request" do
    test "OS21 answers a random token once and keeps only its hash", %{d: d} do
      %{token: token, secret_id: id, expires_at: at} = requested(d)
      assert byte_size(token) == 43

      request = stored(d, id)
      assert request.token_hash == :crypto.hash(:sha256, token)
      assert request.state == :waiting
      assert request.ciphertext == nil
      assert request.expires_at == at
      assert DateTime.diff(at, request.created_at) == 86_400
      refute inspect(Env.db(d.scope)) =~ token
    end

    test "OS21 takes the subject and lifetime rules of a sent secret", %{d: d} do
      for bad <- [
            %{subject: " "},
            %{subject: String.duplicate("a", 201)},
            %{ttl_seconds: 8 * 86_400},
            %{ttl_seconds: 1}
          ] do
        assert code(request(d, bad)) == :invalid_input, inspect(bad)
      end
    end

    test "OS21 with mail the e-mail of who pastes is required; without it is optional", %{d: d} do
      assert code(request(d, %{mail?: true})) == :invalid_input
      assert code(request(d, %{recipient_email: "nonsense"})) == :invalid_input

      %{secret_id: unverified} = requested(d, %{recipient_email: "guest@example.com"})
      assert %{pin_required: false, recipient_email: "guest@example.com"} = stored(d, unverified)

      %{secret_id: verified} = mailed(d)
      assert %{pin_required: true, recipient_email: "guest@example.com"} = stored(d, verified)
    end

    test "OS21 a suspended network and a server without a vault key refuse it and keep nothing",
         %{d: d} do
      vault_key(d, false)
      assert code(request(d)) == :secrets_unavailable
      vault_key(d, true)
      suspend(d)
      assert code(request(d)) == :network_suspended
      assert OMap.values(Env.db(d.scope).secret_requests) == []
    end

    test "OS21 keeps whether a person or an agent made it", %{d: d} do
      %{secret_id: mine} = requested(web(d))
      %{secret_id: theirs} = requested(agent(d))
      assert stored(d, mine).channel == "web"
      assert stored(d, theirs).channel == "agent"
    end
  end

  describe "the paste page" do
    test "OS22 shows who asks and what, and consumes nothing", %{d: d} do
      %{token: token, secret_id: id} = requested(agent(d))

      for _ <- 1..2 do
        {:ok, view} = OpenPaste.run(d, %{token: token})

        assert %{
                 secret_id: ^id,
                 owner: "ana",
                 owner_user_id: @user,
                 subject: "Password of the site router",
                 channel: "agent",
                 pin_required: false
               } = view

        refute Map.has_key?(view, :ciphertext)
      end

      assert {:ok, _} = paste(d, token)
    end
  end

  describe "paste" do
    test "OS23 with mail a missing or wrong PIN stores nothing and keeps the request", %{d: d} do
      %{token: token, secret_id: id} = mailed(d)
      assert code(paste(d, token)) == :invalid_pin
      pin = pin(d, token)
      assert code(paste(d, token, %{pin: wrong(pin)})) == :invalid_pin
      assert %{state: :waiting, ciphertext: nil} = stored(d, id)
      assert :pin_failed in Enum.map(lines(d), & &1.action)
      assert {:ok, _} = paste(d, token, %{pin: pin})
    end

    test "OS23 the PIN has the attempts and the limits of a sent secret", %{d: d} do
      %{token: token} = mailed(d)
      pin = pin(d, token)
      for _ <- 1..5, do: assert(code(paste(d, token, %{pin: wrong(pin)})) == :invalid_pin)
      assert code(paste(d, token, %{pin: pin})) == :invalid_pin

      pin(d, token)
      pin(d, token)
      assert code(RequestPastePin.run(d, %{token: token, ip: "10.0.0.2"})) == :rate_limited
    end

    test "OS23 the limit of a request's whole life outlives the hourly sweep", %{d: d, env: env} do
      %{token: token} =
        requested(d, %{mail?: true, recipient_email: "g@example.com", ttl_seconds: 7 * 86_400})

      for round <- 1..10 do
        pin(d, token)

        if rem(round, 3) == 0 do
          advance(env, 3601)
          {:ok, _} = ExpireSecrets.run(d)
        end
      end

      advance(env, 3601)
      {:ok, _} = ExpireSecrets.run(d)
      assert code(RequestPastePin.run(d, %{token: token, ip: "10.0.0.9"})) == :rate_limited
    end

    test "OS24 one paste: a second one answers as a dead link and changes nothing", %{d: d} do
      %{token: token, secret_id: id} = requested(d)
      assert {:ok, %{secret_id: ^id, owner: "ana"}} = paste(d, token)
      before = stored(d, id)
      assert code(paste(d, token, %{text: "another"})) == :gone
      assert code(OpenPaste.run(d, %{token: token})) == :gone
      assert stored(d, id) == before
    end

    test "OS24 of simultaneous pastes exactly one is stored", %{d: d} do
      %{token: token} = requested(d)

      results =
        1..8
        |> Enum.map(fn n -> Task.async(fn -> paste(d, token, %{text: "text #{n}"}) end) end)
        |> Task.await_many()

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &(match?({:error, _}, &1) and code(&1) == :gone)) == 7
    end

    test "OS25 takes a text of at most 10 KB and stores it sealed", %{d: d} do
      %{token: token, secret_id: id} = requested(d)

      for bad <- ["", String.duplicate("a", 10_241), <<0xFF>>, nil, 7] do
        assert code(paste(d, token, %{text: bad})) == :invalid_input, inspect(bad, limit: 3)
      end

      assert {:ok, result} = paste(d, token)
      refute inspect(result) =~ @text
      assert %{state: :pasted, token_hash: nil} = request = stored(d, id)
      assert is_binary(request.ciphertext) and byte_size(request.iv) == 12
      refute inspect(Env.db(d.scope), limit: :infinity, printable_limit: :infinity) =~ @text
    end

    test "OS25 without a vault key nothing is stored and the request remains", %{d: d} do
      %{token: token, secret_id: id} = requested(d)
      vault_key(d, false)
      assert code(paste(d, token)) == :secrets_unavailable
      assert %{state: :waiting, ciphertext: nil} = stored(d, id)
    end

    test "OS24 the link of who left, of a suspended network and an unknown one answer the same",
         %{d: d} do
      %{token: token} = requested(d)
      assert code(paste(d, "unknown")) == :gone
      assert code(paste(d, "")) == :gone
      suspend(d)
      assert code(paste(d, token)) == :gone
    end
  end

  describe "reveal" do
    test "OS26 the requester reads it once, signed in on the web, and it is destroyed", %{d: d} do
      %{token: token, secret_id: id} = requested(d)
      assert code(reveal(d, id)) == :invalid_transition
      {:ok, _} = paste(d, token)

      assert {:ok, %{content: @text}} = reveal(d, id)
      assert code(reveal(d, id)) == :invalid_transition

      assert %{state: :revealed, ciphertext: nil, iv: nil, token_hash: nil} = stored(d, id)
    end

    test "OS26 nobody else reads it: not another member, not the admin, not a namesake", %{d: d} do
      %{token: token, secret_id: id} = requested(d)
      {:ok, _} = paste(d, token)

      assert code(reveal(d, id, "marta", "u-marta")) == :not_found
      assert code(reveal(d, id, "marta", @user)) == :not_found
      # another account under the requester's old name in the network
      assert code(reveal(d, id, "ana", "another-user")) == :not_found
      assert code(reveal(d, "secretreq_nope")) == :not_found
      assert {:ok, _} = reveal(d, id)
    end

    test "OS26 an agent's key and a call that nobody signed never read it", %{d: d} do
      %{token: token, secret_id: id} = requested(agent(d))
      {:ok, _} = paste(d, token)
      cmd = %{secret_id: id, owner_user_id: @user}

      assert code(RevealRequest.run(agent(d), "ana", cmd)) == :forbidden
      assert code(RevealRequest.run(d, "ana", cmd)) == :forbidden
      assert {:ok, _} = reveal(d, id)
    end

    test "OS26 of simultaneous reveals exactly one gets it", %{d: d} do
      %{token: token, secret_id: id} = requested(d)
      {:ok, _} = paste(d, token)

      results =
        1..8 |> Enum.map(fn _ -> Task.async(fn -> reveal(d, id) end) end) |> Task.await_many()

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    end

    test "OS26 a key that no longer opens it destroys nothing", %{d: d} do
      %{token: token, secret_id: id} = requested(d)
      {:ok, _} = paste(d, token)

      vault_key(d, false)
      assert code(reveal(d, id)) == :secrets_unavailable
      vault_key(d, :other)
      assert code(reveal(d, id)) == :secrets_unavailable
      assert %{state: :pasted} = stored(d, id)

      vault_key(d, true)
      assert {:ok, %{content: @text}} = reveal(d, id)
    end
  end

  describe "cancel and expiry" do
    test "OS27 cancel destroys a waiting or pasted request; only the requester's", %{d: d} do
      %{secret_id: waiting} = requested(d)
      %{secret_id: pasted, token: token} = requested(d)
      {:ok, _} = paste(d, token)

      cancel = fn d, actor, id, user ->
        Cancel.run(d, actor, %{secret_id: id, owner_user_id: user})
      end

      assert code(cancel.(web(d, "marta"), "marta", pasted, "u-marta")) == :not_found
      assert code(cancel.(web(d), "ana", pasted, "another-user")) == :not_found

      for id <- [waiting, pasted] do
        assert {:ok, _} = cancel.(web(d), "ana", id, @user)
        assert %{state: :cancelled, ciphertext: nil, iv: nil, token_hash: nil} = stored(d, id)
        assert code(cancel.(web(d), "ana", id, @user)) == :invalid_transition
      end

      assert code(reveal(d, pasted)) == :invalid_transition
    end

    test "OS27 an agent cancels a request nobody has pasted, never one that was", %{d: d} do
      %{secret_id: waiting} = requested(agent(d))
      %{secret_id: pasted, token: token} = requested(agent(d))
      {:ok, _} = paste(d, token)

      assert {:ok, _} = Cancel.run(agent(d), "ana", %{secret_id: waiting, owner_user_id: @user})

      assert code(Cancel.run(agent(d), "ana", %{secret_id: pasted, owner_user_id: @user})) ==
               :forbidden

      assert %{state: :pasted} = stored(d, pasted)
    end

    test "OS27 the sweep destroys an expired request, pasted or not", %{d: d, env: env} do
      %{secret_id: waiting} = requested(d)
      %{secret_id: pasted, token: token} = requested(d)
      {:ok, _} = paste(d, token)
      advance(env, 86_400)

      assert code(reveal(d, pasted)) == :invalid_transition
      assert {:ok, %{expired: expired}} = ExpireSecrets.run(d)
      assert Enum.sort(expired) == Enum.sort([waiting, pasted])

      for id <- [waiting, pasted] do
        assert %{state: :expired, ciphertext: nil, iv: nil, token_hash: nil} = stored(d, id)
      end
    end

    test "OS27 the list says where each stands, without content, token or hash", %{d: d, env: env} do
      %{token: token} = requested(d, %{subject: "pasted one"})
      {:ok, _} = paste(d, token)
      requested(d, %{subject: "waiting one"})

      {:ok, list} = ListRequests.run(web(d), "ana", %{owner_user_id: @user})

      assert [
               %{subject: "waiting one", state: :waiting},
               %{subject: "pasted one", state: :pasted}
             ] =
               list

      for item <- list do
        for field <- [:ciphertext, :iv, :token_hash, :content, :token],
            do: refute(Map.has_key?(item, field))
      end

      assert {:ok, []} = ListRequests.run(web(d, "marta"), "marta", %{owner_user_id: "u-marta"})
      assert {:ok, []} = ListRequests.run(web(d), "ana", %{owner_user_id: "another-user"})
      advance(env, 86_400)
      {:ok, list} = ListRequests.run(web(d), "ana", %{owner_user_id: @user})
      assert Enum.map(list, & &1.state) == [:expired, :expired]
    end

    test "OS32 the list of a person holds requests and sends, newest first, in pages", %{
      d: d,
      env: env
    } do
      send = %{
        subject: "a send",
        ciphertext: :binary.copy(<<2>>, 40),
        iv: :binary.copy(<<1>>, 12),
        ttl_seconds: nil,
        recipient_email: nil,
        mail?: false,
        owner_user_id: @user
      }

      {:ok, _} = Tejente.Knowledge.Secrets.Application.Create.run(d, "ana", send)
      advance(env, 1)
      requested(d, %{subject: "a request", recipient_email: "g@example.com"})

      {:ok, page} = ListMine.run(d, "ana", %{owner_user_id: @user, limit: 1})
      assert %{total: 2, secrets: [first]} = page
      assert %{kind: "request", subject: "a request", recipient_email: "g@example.com"} = first

      {:ok, %{secrets: [second], next_cursor: nil}} =
        ListMine.run(d, "ana", %{owner_user_id: @user, limit: 1, cursor: page.next_cursor})

      assert %{kind: "send", state: :pending} = second

      assert Enum.sort(Map.keys(first)) ==
               ~w(created_at expires_at kind recipient_email secret_id state subject)a
    end
  end

  describe "audit" do
    test "OS29 records requested, opened, wrong PIN, pasted and collected, with no content", %{
      d: d
    } do
      %{token: token, secret_id: id} =
        requested(agent(d), %{mail?: true, recipient_email: "guest@example.com"})

      {:ok, _} = OpenPaste.run(d, %{token: token})
      pin = pin(d, token)
      paste(d, token, %{pin: wrong(pin)})
      {:ok, _} = paste(d, token, %{pin: pin})
      {:ok, _} = reveal(d, id)

      entries = lines(d)

      assert Enum.map(entries, & &1.action) ==
               [:requested, :opened, :pin_failed, :pasted, :collected]

      assert Enum.all?(entries, &(&1.kind == :request and &1.secret_id == id))

      assert %{actor: "ana", channel: "agent", depositor_email: nil} = hd(entries)

      pasted = Enum.find(entries, &(&1.action == :pasted))

      assert %{
               actor: nil,
               channel: "web",
               depositor_email: "guest@example.com",
               depositor_verified: true
             } = pasted

      assert %{actor: "ana", channel: "web"} = List.last(entries)
      refute inspect(entries) =~ @text
      refute inspect(entries) =~ token
    end

    test "OS29 without mail the depositor is recorded as not verified", %{d: d} do
      %{token: token} = requested(d, %{recipient_email: "guest@example.com"})
      {:ok, _} = paste(d, token)

      assert %{depositor_email: "guest@example.com", depositor_verified: false} =
               Enum.find(lines(d), &(&1.action == :pasted))
    end

    test "OS29 cancelled and expired leave their line, and only the requester and admin read it",
         %{d: d, env: env} do
      %{secret_id: id} = requested(d)
      requested(d)
      {:ok, _} = Cancel.run(agent(d), "ana", %{secret_id: id, owner_user_id: @user})
      advance(env, 86_400)
      {:ok, _} = ExpireSecrets.run(d)

      assert [%{channel: "agent", actor: "ana"}] =
               Enum.filter(lines(d), &(&1.action == :cancelled))

      assert [%{actor: "system:scheduler"}] = Enum.filter(lines(d), &(&1.action == :expired))

      {:ok, %{total: mine}} = AuditLog.run(d, "ana", %{})
      assert mine == length(lines(d))
      assert {:ok, %{total: 0}} = AuditLog.run(d, "luis", %{})
    end
  end
end
