defmodule Tejente.Networks.Networks.Domain.Registration do
  @moduledoc """
  Whether whoever wants to may register on the instance and create a network of their own (OR1), and the limits of
  the networks born that way: how many there may be, how many invitations each one sends in a day (OR4, OR6) and
  the MB of files each one keeps (OR10).
  One for the whole instance; closed until it is opened.
  """

  # how far each limit may go
  @ranges [max_networks: 1..10_000, invitations_per_day: 0..1_000, storage_mb: 1..1_000_000]

  defstruct open: false, max_networks: 50, invitations_per_day: 20, storage_mb: 200

  @type t :: %__MODULE__{
          open: boolean(),
          max_networks: pos_integer(),
          invitations_per_day: non_neg_integer(),
          storage_mb: pos_integer()
        }

  @doc "The limits, in the order they are shown."
  @spec limits() :: [atom()]
  def limits, do: Keyword.keys(@ranges)

  @doc "The registration with `changes`; what they do not name stays."
  @spec change(t(), map()) :: {:ok, t()} | {:error, {:invalid, module(), atom()}}
  def change(%__MODULE__{} = registration, changes) do
    changes = Map.take(changes, [:open | limits()])

    case Enum.find(changes, &(not valid?(&1))) do
      nil -> {:ok, struct!(registration, changes)}
      {field, _} -> {:error, {:invalid, __MODULE__, field}}
    end
  end

  defp valid?({:open, value}), do: is_boolean(value)
  defp valid?({field, value}), do: is_integer(value) and value in @ranges[field]
end
