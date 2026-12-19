defmodule Tejente.Knowledge.Entities.Domain.EntityType do
  @moduledoc """
  A type of entity an area declares (EN1, ADR-060): a name, a kind that gives it meaning (`generic`,
  `system`, `person` or `document`) and a description. Only the owner of the area declares and retires
  types; they belong to the area where they are declared and are not inherited by its sub-areas. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:area, :name, :kind, :declared_by, :declared_at]
  defstruct [:area, :name, :kind, :description, :declared_by, :declared_at]

  @type t :: %__MODULE__{}

  @kinds [:generic, :system, :person, :document]
  @max_name 50
  @max_description 500

  def kinds, do: @kinds

  @doc "The key a name is compared by: ignoring case, accents and the spaces around."
  @spec key(String.t()) :: String.t()
  def key(name) do
    name
    |> to_string()
    |> String.trim()
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
  end

  @doc "A new type: `area`, `name`, `kind`, `description`, `by` and `at`."
  @spec declare(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def declare(attrs) do
    with {:ok, name} <- name(attrs[:name]),
         {:ok, kind} <- kind(attrs[:kind]),
         {:ok, description} <- description(attrs[:description]) do
      {:ok,
       %__MODULE__{
         area: attrs.area,
         name: name,
         kind: kind,
         description: description,
         declared_by: attrs.by,
         declared_at: attrs.at
       }}
    end
  end

  defp name(value) do
    text = String.trim(to_string(value || ""))

    cond do
      text == "" -> invalid("name is required")
      String.length(text) > @max_name -> invalid("name has at most #{@max_name} characters")
      true -> {:ok, text}
    end
  end

  defp kind(value) when value in @kinds, do: {:ok, value}

  defp kind(_value),
    do: invalid("kind is #{Enum.join(@kinds, ", ")}")

  defp description(nil), do: {:ok, nil}

  defp description(value) do
    text = String.trim(to_string(value))

    cond do
      text == "" ->
        {:ok, nil}

      String.length(text) > @max_description ->
        invalid("description has at most #{@max_description} characters")

      true ->
        {:ok, text}
    end
  end

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
