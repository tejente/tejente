defmodule Tejente.Knowledge.ExternalSystems.Domain.Address do
  @moduledoc """
  The form of the address of a system: an `https` or `http` address with a host, without a user, a fragment,
  spaces or control characters, so it can be written in a request as it is. Whether it may be called is the
  sender's to say.
  """

  @max 2000

  @spec parse(term()) :: {:ok, String.t()} | :error
  def parse(value) when is_binary(value) do
    url = String.trim(value)

    with true <- byte_size(url) <= @max,
         true <- url =~ ~r/\A[\x21-\x7E]+\z/,
         {:ok, %URI{scheme: scheme, host: host, userinfo: nil, fragment: nil, port: port}}
         when scheme in ["https", "http"] and is_binary(host) and host != "" <- URI.new(url),
         true <- is_integer(port) and port in 1..65_535 do
      {:ok, url}
    else
      _ -> :error
    end
  end

  def parse(_value), do: :error
end
