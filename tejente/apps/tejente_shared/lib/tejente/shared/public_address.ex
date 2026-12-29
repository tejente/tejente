defmodule Tejente.Shared.PublicAddress do
  @moduledoc """
  Whether an IP address is one of the public internet, for whatever connects to a server somebody named: the
  mail of a network (ADR-118) and the external systems (ADR-141). Of IPv6 only global unicast counts, and none
  that carries an IPv4 address inside (mapped, compatible, NAT64, 6to4, Teredo).
  """

  # "this network", private, CGNAT, loopback, link-local, protocol assignments, documentation, 6to4 relay,
  # benchmarking, multicast and reserved
  @not_public_v4 [
    {<<0, 0, 0, 0>>, 8},
    {<<10, 0, 0, 0>>, 8},
    {<<100, 64, 0, 0>>, 10},
    {<<127, 0, 0, 0>>, 8},
    {<<169, 254, 0, 0>>, 16},
    {<<172, 16, 0, 0>>, 12},
    {<<192, 0, 0, 0>>, 24},
    {<<192, 0, 2, 0>>, 24},
    {<<192, 88, 99, 0>>, 24},
    {<<192, 168, 0, 0>>, 16},
    {<<198, 18, 0, 0>>, 15},
    {<<198, 51, 100, 0>>, 24},
    {<<203, 0, 113, 0>>, 24},
    {<<224, 0, 0, 0>>, 3}
  ]
  # within 2000::/3: protocol assignments (Teredo), documentation and 6to4
  @not_public_v6 [
    {<<0x2001::16, 0::16>>, 23},
    {<<0x2001::16, 0x0DB8::16>>, 32},
    {<<0x2002::16>>, 16},
    {<<0x3FFF::16, 0::16>>, 20}
  ]

  @spec public?(:inet.ip_address()) :: boolean()
  def public?({a, b, c, d}) do
    ip = <<a, b, c, d>>
    not Enum.any?(@not_public_v4, fn {net, bits} -> within?(ip, net, bits) end)
  end

  def public?({a, b, c, d, e, f, g, h}) do
    ip = <<a::16, b::16, c::16, d::16, e::16, f::16, g::16, h::16>>

    within?(ip, <<0x20>>, 3) and
      not Enum.any?(@not_public_v6, fn {net, bits} -> within?(ip, net, bits) end)
  end

  defp within?(ip, net, bits) do
    <<prefix::size(^bits), _::bitstring>> = ip
    <<wanted::size(^bits), _::bitstring>> = net
    prefix == wanted
  end
end
