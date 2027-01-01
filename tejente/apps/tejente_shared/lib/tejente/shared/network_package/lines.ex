defmodule Tejente.Shared.NetworkPackage.Lines do
  @moduledoc """
  What a line of a package somebody else wrote may say (NI3): the fields its table declares and no more, no
  network but that of the package, and identifiers that cannot be taken for markup. The types of the columns
  are the database's to say, of the context that takes the lines.
  """
  alias Tejente.Shared.NetworkPackage.Table

  # what somebody outside Tejente chose, any text: the request of an agent, the event of another system, the id
  # an entity has in its own, and the id an external system gave a note
  @free_columns ~w(external_id request_id source_id)
  @free_ids %{"knowledge.work_notes" => "id"}

  # an identifier is written in pages and addresses
  @unsafe ~r/[<>"'`\x00-\x1F\x7F]/
  @max_id 300

  @doc "The bytes an identifier has at most."
  def max_id, do: @max_id

  @doc "The fields a line of `table` may have: its columns, what is carried instead of one and what is added."
  @spec fields(Table.t()) :: [String.t()]
  def fields(%Table{} = table) do
    table.columns ++
      Enum.map(table.carried_as, fn {_column, {field, _}} -> field end) ++ Map.keys(table.added)
  end

  @doc "`:ok`, or why `line` of `table`, of the network `network`, is refused."
  @spec check(Table.t(), term(), String.t()) :: :ok | {:error, String.t()}
  def check(%Table{} = table, %{} = line, network) do
    allowed = fields(table)
    own = if table.name == "networks.networks", do: "id", else: "network_id"

    cond do
      field = Enum.find(Map.keys(line), &(&1 not in allowed)) ->
        {:error, "the column #{inspect(field)} is not one of #{table.name}"}

      own in allowed and line[own] != network ->
        {:error, "a row of #{table.name} names another network"}

      field = Enum.find(Map.keys(line), &(not value?(table.name, &1, line[&1]))) ->
        {:error, "the identifier in #{inspect(field)} of #{table.name} is not one"}

      true ->
        :ok
    end
  end

  def check(%Table{name: name}, _line, _network),
    do: {:error, "a line of #{name} is not an object"}

  @doc "Whether `id` may be an identifier (or nothing)."
  @spec safe?(term()) :: boolean()
  def safe?(nil), do: true
  def safe?(id) when is_integer(id), do: true

  def safe?(id) when is_binary(id),
    do: byte_size(id) <= @max_id and String.valid?(id) and not Regex.match?(@unsafe, id)

  def safe?(_), do: false

  defp value?(table, field, value) do
    cond do
      field in @free_columns or @free_ids[table] == field -> is_nil(value) or is_binary(value)
      identifier?(field) -> safe?(value)
      true -> true
    end
  end

  defp identifier?(field),
    do: field == "id" or String.ends_with?(field, "_id") or field in ~w(actor_id recipient area)
end
