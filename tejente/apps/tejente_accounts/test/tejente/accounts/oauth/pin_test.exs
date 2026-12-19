defmodule Tejente.Accounts.OAuth.PinTest do
  @moduledoc "OA2, OA3, OA8 (request 12): the PIN of the e-mail door and the record of connections."
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.OAuth.{EctoRepository, Pin, RecordConnection, RequestPin, VerifyPin}

  @user_id "7c1f1a52-8e44-4f56-a04e-2b0f6a0c9a11"
  @email "laura@example.com"

  defmodule Users do
    @moduledoc false
    # laura@example.com and the numbered people (person-1@example.com …) exist; nobody else does
    def search_by_email(%{value: "laura@example.com"}),
      do: %{
        id: Tejente.Accounts.Shared.Domain.UserId.new!("7c1f1a52-8e44-4f56-a04e-2b0f6a0c9a11")
      }

    def search_by_email(%{value: "person-" <> _}),
      do: %{id: Tejente.Accounts.Shared.Domain.UserId.new!(Ecto.UUID.generate())}

    def search_by_email(_email), do: nil
  end

  defmodule Members do
    @moduledoc false
    def member?(_user, network), do: network in ["red-de-pruebas", "red-b"]
  end

  defmodule Clock do
    @moduledoc "A clock the test moves."
    def utc_now, do: Process.get(:now, ~U[2026-12-15 12:00:00.000000Z])
  end

  defp deps,
    do: %{repository: EctoRepository, users: Users, members: Members, clock: Clock}

  defp request(overrides) do
    Map.merge(
      %{
        email: @email,
        network: "red-de-pruebas",
        client_name: "Muse",
        scopes: ["read", "net:red-de-pruebas"],
        ip: "203.0.113.7"
      },
      overrides
    )
  end

  defp ask(overrides \\ %{}), do: RequestPin.run(request(overrides), deps())
  defp tick(seconds), do: Process.put(:now, DateTime.add(Clock.utc_now(), seconds, :second))

  setup do
    Process.delete(:now)
    :ok
  end

  describe "the PIN" do
    test "OA2 is six digits, random, and verifies only itself" do
      {pin, salt, hash} = Pin.generate()
      assert pin =~ ~r/^\d{6}$/
      assert Pin.valid?(pin, salt, hash)
      refute Pin.valid?("000000" |> then(&if(&1 == pin, do: "000001", else: &1)), salt, hash)
      refute Pin.valid?("12345", salt, hash)
      refute Pin.valid?(nil, salt, hash)
      refute Pin.valid?(pin, :crypto.strong_rand_bytes(16), hash)
    end
  end

  describe "asking for a PIN" do
    test "OA3 a member gets a delivery; the PIN is not stored in clear" do
      assert {:ok, %{request_id: id, delivery: delivery}} = ask()
      assert delivery.to == @email and delivery.network == "red-de-pruebas"
      assert delivery.pin =~ ~r/^\d{6}$/
      assert delivery.client_name == "Muse"

      %{rows: [[hash, salt]]} =
        Repo.query!("SELECT pin_hash, salt FROM accounts.oauth_pins WHERE id = $1", [
          Ecto.UUID.dump!(id)
        ])

      assert hash == Pin.hash(delivery.pin, salt)
      refute String.contains?(inspect(hash), delivery.pin)
    end

    test "OA3 the answer is the same for a stranger, a non-member and a bad address: a request id and no mail" do
      assert {:ok, %{request_id: a, delivery: nil}} = ask(%{email: "nobody@example.com"})
      assert {:ok, %{request_id: b, delivery: nil}} = ask(%{network: "red-ajena"})
      assert {:ok, %{request_id: c, delivery: nil}} = ask(%{email: "not an address"})
      assert [a, b, c] |> Enum.all?(&match?({:ok, _}, Ecto.UUID.cast(&1)))

      # and nothing was kept
      assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM accounts.oauth_pins")
    end

    test "OA3 an incomplete request is an error, not a silent decoy" do
      assert {:error, {:invalid, _, :request}} = ask(%{email: ""})
      assert {:error, {:invalid, _, :request}} = ask(%{client_name: "  "})
      assert {:error, {:invalid, _, :request}} = ask(%{scopes: []})
    end

    test "OA2 at most 3 PINs per address and hour, silently; the hour passes and it opens again" do
      for _ <- 1..3, do: assert({:ok, %{delivery: %{pin: _}}} = ask())
      assert {:ok, %{delivery: nil}} = ask()

      tick(3601)
      assert {:ok, %{delivery: %{pin: _}}} = ask()
    end

    test "OA2 at most 10 PINs per IP and hour, whoever they are for; another IP is free" do
      for n <- 1..10,
          do: assert({:ok, %{delivery: %{}}} = ask(%{email: "person-#{n}@example.com"}))

      assert {:ok, %{delivery: nil}} = ask(%{email: "person-11@example.com"})
      assert {:ok, %{delivery: %{}}} = ask(%{email: "person-11@example.com", ip: "198.51.100.9"})
    end
  end

  describe "verifying" do
    defp pin!(overrides \\ %{}) do
      {:ok, %{request_id: id, delivery: %{pin: pin}}} = ask(overrides)
      {id, pin}
    end

    defp verify(id, pin), do: VerifyPin.run(%{request_id: id, pin: pin}, deps())

    test "OA2 the right PIN opens the connection once, with what was asked" do
      {id, pin} = pin!()

      assert {:ok,
              %{
                user_id: @user_id,
                email: @email,
                network: "red-de-pruebas",
                client_name: "Muse",
                scopes: ["read", "net:red-de-pruebas"]
              }} = verify(id, pin)

      # it works once
      assert {:error, :invalid_pin} = verify(id, pin)
    end

    test "OA2 a wrong PIN is refused, and five attempts close it even for the right one" do
      {id, pin} = pin!()
      wrong = if pin == "000000", do: "000001", else: "000000"

      for _ <- 1..5, do: assert({:error, :invalid_pin} = verify(id, wrong))
      assert {:error, :invalid_pin} = verify(id, pin)
    end

    test "OA2 the PIN expires after 10 minutes" do
      {id, pin} = pin!()
      tick(601)
      assert {:error, :invalid_pin} = verify(id, pin)
    end

    test "OA2 it works just before it expires" do
      {id, pin} = pin!()
      tick(599)
      assert {:ok, _} = verify(id, pin)
    end

    test "OA2 every failure looks the same: unknown request, malformed id, not a PIN" do
      {id, _pin} = pin!()
      assert {:error, :invalid_pin} = verify(Ecto.UUID.generate(), "123456")
      assert {:error, :invalid_pin} = verify("nope", "123456")
      assert {:error, :invalid_pin} = verify(nil, "123456")
      assert {:error, :invalid_pin} = verify(id, nil)
      assert {:error, :invalid_pin} = verify(id, "abcdef")
    end

    test "OA2 a PIN belongs to its request: another request's PIN does not open this one" do
      {id1, _} = pin!()
      {_id2, pin2} = pin!()

      assert {:error, :invalid_pin} =
               verify(id1, pin2) |> then(&if(pin2 == nil, do: &1, else: &1))
    end
  end

  describe "connections" do
    test "OA8 every connection is recorded with who, which client, the network, the scopes and how it came in" do
      assert {:ok, %{id: id}} =
               RecordConnection.run(
                 %{
                   user_id: @user_id,
                   network: "red-de-pruebas",
                   client_id: "client-1",
                   client_name: "Muse",
                   scopes: ["read"]
                 },
                 deps()
               )

      user_bin = Ecto.UUID.dump!(@user_id)

      assert %{rows: [[^user_bin, "red-de-pruebas", "client-1", "Muse", ["read"], "oauth"]]} =
               Repo.query!(
                 "SELECT user_id, network_id, client_id, client_name, scopes, via FROM accounts.oauth_connections WHERE id = $1",
                 [Ecto.UUID.dump!(id)]
               )
    end
  end
end
