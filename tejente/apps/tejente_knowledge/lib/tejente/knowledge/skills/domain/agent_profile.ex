defmodule Tejente.Knowledge.Skills.Domain.AgentProfile do
  @moduledoc """
  What an agent says about itself so the library can tell which versions suit it (SK28): its `kind`
  (`claude-code`, `muse`, any slug it chooses) and what it `has` (`bash`, `python3`, … tokens a version may
  require). An agent that declares nothing has nothing: it is of no kind and has nothing, so it is offered only
  the versions that ask for nothing. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  defstruct kind: nil, has: []

  @type t :: %__MODULE__{kind: String.t() | nil, has: [String.t()]}

  @max_items 50
  @token ~r/^[A-Za-z0-9][A-Za-z0-9._:+-]{0,63}$/

  @doc "The profile an agent declared, checked; `nil` is an agent that declares nothing."
  @spec parse(term()) :: {:ok, t()} | {:error, DomainError.t()}
  def parse(nil), do: {:ok, %__MODULE__{}}
  def parse(%__MODULE__{} = profile), do: {:ok, profile}

  def parse(%{} = given) do
    kind = Map.get(given, :kind)
    has = Map.get(given, :has, [])

    cond do
      not (is_nil(kind) or token?(kind)) ->
        invalid("agent kind is a short name such as claude-code")

      not token_list?(has) ->
        invalid("agent has is a list of short names, e.g. bash and python3")

      true ->
        {:ok, %__MODULE__{kind: kind, has: Enum.uniq(has)}}
    end
  end

  def parse(_other), do: invalid("agent is an object with kind and has")

  @doc "Whether `value` is a list of at most #{@max_items} valid tokens (also used for what a version requires)."
  @spec token_list?(term()) :: boolean()
  def token_list?(list),
    do: is_list(list) and length(list) <= @max_items and Enum.all?(list, &token?/1)

  defp token?(value), do: is_binary(value) and Regex.match?(@token, value)

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
