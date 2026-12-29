defmodule TejenteWeb.ExternalSystemFields do
  @moduledoc "What an administrator writes of an external system. The address is never printed."
  @derive {Inspect, except: [:address]}
  defstruct name: "", address: "", scope: "all", areas: []

  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem

  @doc "The fields of the values a system has."
  def of(system) do
    current = ExternalSystem.current(system)
    {scope, areas} = if current.areas == :all, do: {"all", []}, else: {"list", current.areas}
    %__MODULE__{name: system.name, address: current.url || "", scope: scope, areas: areas}
  end

  @doc "What was typed, over `fields`."
  def written(%__MODULE__{} = fields, params) when is_map(params) do
    %__MODULE__{
      name: text(params, "name", fields.name),
      address: text(params, "address", fields.address),
      scope: text(params, "scope", fields.scope),
      areas: list(params, "areas", fields.areas)
    }
  end

  def written(fields, _params), do: fields

  @doc "The areas as the use cases take them."
  def areas(%__MODULE__{scope: "list", areas: areas}), do: areas
  def areas(%__MODULE__{}), do: :all

  defp text(params, key, default) do
    case params do
      %{^key => value} when is_binary(value) -> value
      _ -> default
    end
  end

  # an unchecked list of checkboxes sends only the hidden empty value
  defp list(params, key, default) do
    case params do
      %{^key => values} when is_list(values) -> Enum.reject(values, &(&1 == ""))
      _ -> default
    end
  end
end
