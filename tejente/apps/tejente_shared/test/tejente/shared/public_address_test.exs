defmodule Tejente.Shared.PublicAddressTest do
  use ExUnit.Case, async: true

  alias Tejente.Shared.PublicAddress

  defp address(text) do
    {:ok, address} = :inet.parse_address(String.to_charlist(text))
    address
  end

  test "XS9 loopback, private, link-local, unique local, CGNAT, metadata, zero and multicast are not public" do
    for text <-
          ~w(127.0.0.1 10.0.0.1 172.16.0.1 172.31.255.255 192.168.1.1 169.254.0.1 169.254.169.254
                   100.64.0.1 0.0.0.0 224.0.0.1 255.255.255.255 ::1 :: fe80::1 fc00::1 fd00:ec2::254 ff02::1
                   ::ffff:127.0.0.1 ::ffff:93.184.216.34 ::127.0.0.1 64:ff9b::7f00:1 2002:7f00:1::1 2001::1
                   2001:db8::1),
        do: refute(PublicAddress.public?(address(text)), text)
  end

  test "XS9 an address of the public internet is public" do
    for text <- ~w(93.184.216.34 8.8.8.8 172.32.0.1 2606:4700::1111),
        do: assert(PublicAddress.public?(address(text)), text)
  end
end
