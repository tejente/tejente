defmodule Tejente.Knowledge.ExternalSystems.Domain.PhaseCode do
  @moduledoc """
  The code of the links of a phase (ADR-143). Pure. It says the network and the delivery, and signs both with
  the system, the work, its visit and the generation: nothing of it is stored, so a retry carries the same
  code, and a new generation ends the one before.
  """
  alias Tejente.Knowledge.ExternalSystems.Domain.Delivery

  # the days a code is worth, from the first delivery
  @days 7
  # longer than any code of ours: what is longer is not looked at
  @max_length 400

  @doc "What the server signs: every part apart, so that no two readings give the same bytes."
  @spec material(String.t(), Delivery.t()) :: binary()
  def material(network_id, %Delivery{} = d),
    do:
      Enum.join(
        [network_id, d.system_id, d.work_id, d.visit, d.id, d.generation],
        <<0>>
      )

  @spec encode(String.t(), String.t(), binary()) :: String.t()
  def encode(network_id, delivery_id, mac),
    do: Enum.join([encoded(network_id), delivery_id, encoded(mac)], ".")

  @doc "The network, the delivery and the signature a code names, none of them checked yet."
  @spec parse(term()) :: {:ok, String.t(), String.t(), binary()} | :error
  def parse(code) when is_binary(code) and byte_size(code) <= @max_length do
    with [network, delivery, mac] <- String.split(code, "."),
         {:ok, network} <- canonical(network),
         {:ok, mac} <- canonical(mac),
         true <- plain?(network) and plain?(delivery) do
      {:ok, network, delivery, mac}
    else
      _ -> :error
    end
  end

  def parse(_code), do: :error

  @doc "A first delivery at this time or before is of a code that has ended at `now`."
  @spec delivered_before(DateTime.t()) :: DateTime.t()
  def delivered_before(now), do: DateTime.add(now, -@days, :day)

  @doc "Until when the code of a delivery is worth; before its first delivery, counting from `now`."
  @spec expires_at(Delivery.t(), DateTime.t()) :: DateTime.t()
  def expires_at(%Delivery{first_delivered_at: first}, now),
    do: DateTime.add(first || now, @days, :day)

  # no id holds a NUL, and Postgres raises when asked for one
  defp plain?(text), do: text != "" and String.printable?(text)

  defp encoded(text), do: Base.url_encode64(text, padding: false)
  # one way of writing each: the bits of the last character that say nothing are zero
  defp canonical(text) do
    with {:ok, bytes} <- Base.url_decode64(text, padding: false),
         true <- encoded(bytes) == text,
         do: {:ok, bytes}
  end
end
