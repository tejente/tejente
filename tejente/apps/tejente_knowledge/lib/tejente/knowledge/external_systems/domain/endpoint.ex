defmodule Tejente.Knowledge.ExternalSystems.Domain.Endpoint do
  @moduledoc """
  Where and how a system is reached: its address, its signing secret and the areas it is allowed. `pin_at` says
  when the PIN was given for these values and is used only while they wait for the test. Neither the address
  nor the secret is ever printed.
  """

  @derive {Inspect, except: [:url, :secret]}
  defstruct [:url, :secret, :pin_at, areas: :all]

  @type areas :: :all | [String.t()]
  @type t :: %__MODULE__{
          url: String.t() | nil,
          secret: String.t() | nil,
          areas: areas(),
          pin_at: DateTime.t() | nil
        }

  @doc "Whether `areas` reaches nothing that `than` does not."
  @spec within?(areas(), areas()) :: boolean()
  def within?(_areas, :all), do: true
  def within?(:all, _than), do: false
  def within?(areas, than), do: areas -- than == []

  @spec intersect(areas(), areas()) :: areas()
  def intersect(:all, areas), do: areas
  def intersect(areas, :all), do: areas
  def intersect(a, b), do: Enum.filter(a, &(&1 in b))

  @doc "The name or address of the host, with its port when it is not the usual one; nil when unreadable."
  @spec host(t() | nil) :: String.t() | nil
  def host(%__MODULE__{url: url}) when is_binary(url) do
    case URI.parse(url) do
      %URI{host: host, port: port, scheme: scheme} ->
        host = if String.contains?(host, ":"), do: "[#{host}]", else: host
        if port == URI.default_port(scheme), do: host, else: "#{host}:#{port}"
    end
  end

  def host(_), do: nil

  @doc "Whether the address and the secret it holds could not be opened."
  @spec unreadable?(t() | nil) :: boolean()
  def unreadable?(%__MODULE__{url: nil, secret: nil}), do: true
  def unreadable?(_), do: false
end
