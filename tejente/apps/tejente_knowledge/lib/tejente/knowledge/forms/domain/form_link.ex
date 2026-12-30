defmodule Tejente.Knowledge.Forms.Domain.FormLink do
  @moduledoc """
  An open link of a published form (FM59, FM60, ADR-153): whoever holds it sends through that form, with no
  account, and reads nothing else. It has a name to tell it apart, an optional end and a limit of submissions
  a day (UTC). Only the hash of its token is kept, so the link is shown once. `uses` and `last_used_at`
  say how much it was used. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :form_id, :area, :name, :created_by, :created_at]
  defstruct [
    :id,
    :form_id,
    :area,
    :name,
    :token_hash,
    :created_by,
    :created_at,
    :ends_at,
    :revoked_by,
    :revoked_at,
    :last_used_at,
    uses: 0,
    daily_limit: 100
  ]

  @type t :: %__MODULE__{}

  @max_alive 10
  @default_limit 100
  @max_limit 1000
  @max_name 100
  @token_bytes 32

  def max_alive, do: @max_alive
  def default_limit, do: @default_limit
  def max_limit, do: @max_limit

  @doc "A new token, 256 random bits, and the hash that is kept of it."
  @spec new_token() :: {String.t(), binary()}
  def new_token do
    token = @token_bytes |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    {token, hash_token(token)}
  end

  @spec hash_token(binary()) :: binary()
  def hash_token(token) when is_binary(token), do: :crypto.hash(:sha256, token)

  @doc "`attrs`: `id`, `form_id`, `area`, `name`, `token_hash`, `by`, `at`, `ends_at`, `daily_limit`."
  @spec new(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def new(attrs) do
    name = name(attrs.name)
    limit = attrs[:daily_limit] || @default_limit
    ends_at = attrs[:ends_at]

    cond do
      is_nil(name) ->
        invalid("A link needs a name of 1 to #{@max_name} characters")

      not limit?(limit) ->
        invalid_limit()

      not (is_nil(ends_at) or
               (is_struct(ends_at, DateTime) and DateTime.after?(ends_at, attrs.at))) ->
        invalid("endsAt is a date and time still to come")

      true ->
        {:ok,
         %__MODULE__{
           id: attrs.id,
           form_id: attrs.form_id,
           area: attrs.area,
           name: name,
           token_hash: attrs.token_hash,
           created_by: attrs.by,
           created_at: attrs.at,
           ends_at: ends_at,
           daily_limit: limit
         }}
    end
  end

  # one line, with nothing that hides or reorders what comes after it
  defp name(value) when is_binary(value) do
    if String.valid?(value) do
      name = value |> String.replace(~r/[\p{Cc}\p{Cf}\x{2028}\x{2029}]/u, "") |> String.trim()
      if name != "" and String.length(name) <= @max_name, do: name
    end
  end

  defp name(_value), do: nil

  @doc "`:revoked`, `:ended` or `:active` at `now`."
  @spec state(t(), DateTime.t()) :: :active | :revoked | :ended
  def state(%__MODULE__{revoked_at: %DateTime{}}, _now), do: :revoked
  def state(%__MODULE__{ends_at: nil}, _now), do: :active

  def state(%__MODULE__{ends_at: ends_at}, now),
    do: if(DateTime.after?(ends_at, now), do: :active, else: :ended)

  def alive?(%__MODULE__{} = link, now), do: state(link, now) == :active

  def revoke(%__MODULE__{revoked_at: nil} = link, by, at),
    do: {:ok, %{link | revoked_by: by, revoked_at: at}}

  def revoke(%__MODULE__{} = link, _by, _at),
    do: {:error, DomainError.new(:invalid_transition, "Link #{link.id} is already revoked")}

  @doc "Another limit a day for a link that is alive at `at` (FM78)."
  @spec limit(t(), term(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def limit(%__MODULE__{} = link, value, at) do
    case {state(link, at), limit?(value)} do
      {:active, true} ->
        {:ok, %{link | daily_limit: value}}

      {:active, false} ->
        invalid_limit()

      {state, _} ->
        {:error, DomainError.new(:invalid_transition, "Link #{link.id} is #{state}")}
    end
  end

  defp limit?(value), do: is_integer(value) and value in 1..@max_limit

  defp invalid_limit, do: invalid("dailyLimit of a link goes from 1 to #{@max_limit}")

  @doc "One more submission came by it."
  def used(%__MODULE__{} = link, at), do: %{link | uses: link.uses + 1, last_used_at: at}

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
