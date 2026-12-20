defmodule Tejente.Knowledge.Cases.Application.Search do
  @moduledoc """
  workflow case-search (WF21): the cases of the areas the actor sees, newest first. `cmd`: `area`, `states`
  (`open`, `done`, `cancelled`), `id` (of the workflow), `text` (in the name), `limit` (1–100, default 20) and
  `cursor`. Returns `{:ok, %{cases, total, next_cursor}}`.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> search(d, actor_id, cmd) end)

  defp search(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = limit!(cmd[:limit])
    from = cursor!(cmd[:cursor])
    areas = Support.areas!(d, actor, cmd[:area])
    text = String.downcase(to_string(cmd[:text] || ""))

    matching =
      d.cases.list(d.scope, %{areas: areas, states: states!(cmd[:states])})
      |> Enum.filter(
        &(matches?(&1, cmd[:id]) and String.contains?(String.downcase(&1.name), text))
      )
      |> Enum.sort_by(&key/1)

    {shown, more} =
      matching |> Enum.filter(&(is_nil(from) or key(&1) > from)) |> Enum.split(limit)

    %{
      cases: Enum.map(shown, &Support.summary(d, &1)),
      total: length(matching),
      next_cursor: if(more != [], do: encode(key(List.last(shown))))
    }
  end

  defp matches?(_c, nil), do: true
  defp matches?(c, workflow_id), do: c.workflow_id == workflow_id

  defp limit!(nil), do: @default
  defp limit!(n) when is_integer(n) and n >= 1 and n <= @max, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit must be between 1 and #{@max}")

  defp states!(states) when states in [nil, []], do: nil

  defp states!(states) do
    if Enum.all?(states, &(&1 in Case.states())),
      do: states,
      else: Context.fail!(:invalid_input, "state is #{Enum.join(Case.states(), ", ")}")
  end

  defp key(%Case{created_at: at, id: id}), do: {-DateTime.to_unix(at, :microsecond), id}

  defp encode(key), do: Base.url_encode64(:erlang.term_to_binary({:case, key}), padding: false)

  defp cursor!(nil), do: nil

  defp cursor!(cursor) do
    with true <- is_binary(cursor),
         {:ok, bin} <- Base.url_decode64(cursor, padding: false),
         {:case, {at, id}} <- safe_term(bin) do
      {at, id}
    else
      _ -> Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")
    end
  end

  defp safe_term(bin) do
    :erlang.binary_to_term(bin, [:safe])
  rescue
    ArgumentError -> :error
  end
end
