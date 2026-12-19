defmodule Tejente.Networks.Settings.Infrastructure.Persistence.JsonList do
  @moduledoc "A JSON array in a `jsonb` column (Ecto's `:map` only takes objects)."
  use Ecto.Type

  @impl true
  def type, do: :map

  @impl true
  def cast(list) when is_list(list), do: {:ok, list}
  def cast(_other), do: :error

  @impl true
  def load(list) when is_list(list), do: {:ok, list}
  def load(_other), do: :error

  @impl true
  def dump(list) when is_list(list), do: {:ok, list}
  def dump(_other), do: :error
end
