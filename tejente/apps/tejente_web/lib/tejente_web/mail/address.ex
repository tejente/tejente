defmodule TejenteWeb.Mail.Address do
  @moduledoc """
  Where the mail of a network may be sent (ML6, ADR-118). A network writes the server, so without this check it
  could explore the internal network of whoever hosts Tejente: only ports 465, 587 and 2525, and only when
  every address of the name is a public one. The name is resolved here, once, and the connection goes to the
  address this answers. `allow_private` (`TEJENTE_MAIL_ALLOW_PRIVATE=true`) lifts both limits.
  """
  @ports [465, 587, 2525]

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
  @timeout 5_000

  @type lookup :: (charlist(), :inet | :inet6 -> {:ok, [:inet.ip_address()]} | {:error, term()})

  @doc "The ports a network may use."
  def ports, do: @ports

  @doc "Options: `allow_private` and `lookup` (for tests)."
  @spec resolve(String.t(), pos_integer(), keyword()) ::
          {:ok, :inet.ip_address()} | {:error, :refused_port | :refused_address | :unresolved}
  def resolve(host, port, opts \\ []) do
    allow? = Keyword.get(opts, :allow_private, false) == true
    lookup = Keyword.get(opts, :lookup) || (&:inet.getaddrs(&1, &2, @timeout))

    if allow? or port in @ports,
      do: check(addresses(String.to_charlist(host), lookup), allow?),
      else: {:error, :refused_port}
  end

  defp check([], _allow?), do: {:error, :unresolved}

  defp check(addresses, allow?) do
    if allow? or Enum.all?(addresses, &public?/1),
      do: {:ok, Enum.find(addresses, hd(addresses), &(tuple_size(&1) == 4))},
      else: {:error, :refused_address}
  end

  defp addresses(host, lookup) do
    case :inet.parse_address(host) do
      {:ok, address} -> [address]
      {:error, _} -> Enum.flat_map([:inet, :inet6], &found(lookup.(host, &1)))
    end
  end

  defp found({:ok, addresses}), do: addresses
  defp found({:error, _}), do: []

  @doc """
  Whether an address is one of the public internet. Of IPv6 only global unicast counts, and none that carries
  an IPv4 address inside (mapped, compatible, NAT64, 6to4, Teredo).
  """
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
