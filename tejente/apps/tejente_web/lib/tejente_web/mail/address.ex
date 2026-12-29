defmodule TejenteWeb.Mail.Address do
  @moduledoc """
  Where the mail of a network may be sent (ML6, ADR-118). A network writes the server, so without this check it
  could explore the internal network of whoever hosts Tejente: only ports 465, 587 and 2525, and only when
  every address of the name is a public one. The name is resolved here, once, and the connection goes to the
  address this answers. `allow_private` (`TEJENTE_MAIL_ALLOW_PRIVATE=true`) lifts both limits.
  """
  @ports [465, 587, 2525]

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

  @doc "Whether an address is one of the public internet (`Tejente.Shared.PublicAddress`)."
  @spec public?(:inet.ip_address()) :: boolean()
  defdelegate public?(address), to: Tejente.Shared.PublicAddress
end
