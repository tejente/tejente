defmodule TejenteWeb.Mail.AddressTest do
  # ML6: where the mail of a network may be sent.
  use ExUnit.Case, async: true

  alias TejenteWeb.Mail.Address

  defp lookup(v4, v6 \\ []) do
    fn
      _, :inet -> {:ok, v4}
      _, :inet6 -> {:ok, v6}
    end
  end

  @refused ~w(127.0.0.1 127.9.9.9 0.0.0.0 10.1.2.3 172.16.0.1 172.31.255.255 192.168.1.1 169.254.169.254
              100.64.0.1 224.0.0.1 255.255.255.255 ::1 :: fe80::1 fc00::1 fd12:3456::1 ::ffff:127.0.0.1
              ::ffff:8.8.8.8 ::127.0.0.1 64:ff9b::a00:1 2002:a00:1::1 2001:db8::1 2001::1 ff02::1)

  test "ML6 loopback, private, link-local and IPv4-in-IPv6 addresses are refused" do
    for address <- @refused do
      {:ok, ip} = :inet.parse_address(to_charlist(address))
      refute Address.public?(ip), address
      assert {:error, :refused_address} = Address.resolve(address, 587), address
    end
  end

  test "ML6 public addresses are accepted, IPv4 first" do
    for address <- ~w(8.8.8.8 172.32.0.1 193.0.0.1 2a00:1450:4001::1b 2606:4700::6810) do
      {:ok, ip} = :inet.parse_address(to_charlist(address))
      assert Address.public?(ip), address
    end

    found = lookup([{93, 184, 216, 34}], [{0x2606, 0x4700, 0, 0, 0, 0, 0, 1}])
    assert {:ok, {93, 184, 216, 34}} = Address.resolve("mail.example", 465, lookup: found)
  end

  test "ML6 a name that resolves to a private address among others is refused" do
    mixed = lookup([{93, 184, 216, 34}, {10, 0, 0, 1}])
    assert {:error, :refused_address} = Address.resolve("mail.example", 587, lookup: mixed)
    v6 = lookup([{93, 184, 216, 34}], [{0, 0, 0, 0, 0, 0, 0, 1}])
    assert {:error, :refused_address} = Address.resolve("mail.example", 587, lookup: v6)
    assert {:error, :unresolved} = Address.resolve("mail.example", 587, lookup: lookup([]))
  end

  test "ML6 only the ports 465, 587 and 2525, refused before the name is looked up" do
    never = fn _, _ -> flunk("looked up") end

    for port <- [25, 80, 5432, 2526] do
      assert {:error, :refused_port} = Address.resolve("mail.example", port, lookup: never)
    end

    public = lookup([{93, 184, 216, 34}])

    for port <- Address.ports(),
        do: assert({:ok, _} = Address.resolve("m.es", port, lookup: public))
  end

  test "ML6 the setting of the server lifts both limits" do
    assert {:ok, {127, 0, 0, 1}} = Address.resolve("127.0.0.1", 25, allow_private: true)
  end
end
