defmodule Tejente.Knowledge.Shared.Application.Page do
  @moduledoc """
  What the paged lists share (PG1, PG2): the limit asked for and the cursor, which holds the sort key of the
  last item shown under the tag of its list, so a list refuses the cursor of another.
  """
  alias Tejente.Knowledge.Shared.Application.Context

  @spec limit!(term(), pos_integer(), pos_integer()) :: pos_integer()
  def limit!(nil, default, _max), do: default
  def limit!(n, _default, max) when is_integer(n) and n >= 1 and n <= max, do: n

  def limit!(_limit, _default, max),
    do: Context.fail!(:invalid_input, "limit must be between 1 and #{max}")

  @spec encode(atom(), term()) :: String.t()
  def encode(tag, key),
    do: Base.url_encode64(:erlang.term_to_binary({tag, key}), padding: false)

  @doc "The key in `cursor`, `nil` without one. `valid?` says whether the key has the shape of the list's."
  @spec cursor!(atom(), term(), (term() -> boolean())) :: term()
  def cursor!(tag, cursor, valid? \\ fn _key -> true end)
  def cursor!(_tag, nil, _valid?), do: nil

  def cursor!(tag, cursor, valid?) do
    with true <- is_binary(cursor),
         {:ok, bin} <- Base.url_decode64(cursor, padding: false),
         {^tag, key} <- safe_term(bin),
         true <- valid?.(key) do
      key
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
