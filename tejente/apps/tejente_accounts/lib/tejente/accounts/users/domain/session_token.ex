defmodule Tejente.Accounts.Users.Domain.SessionToken do
  @moduledoc """
  A login session. The browser keeps the random token; only its SHA-256 is
  stored, so a database leak does not leak sessions.
  """
  alias Tejente.Accounts.Shared.Domain.UserId

  @max_agent 255

  @enforce_keys [:token_hash, :user_id, :context, :inserted_at]
  defstruct [:token_hash, :user_id, :context, :inserted_at, :user_agent]

  @type t :: %__MODULE__{
          token_hash: binary(),
          user_id: String.t(),
          context: String.t(),
          inserted_at: DateTime.t(),
          user_agent: String.t() | nil
        }

  @doc """
  Returns `{token_for_the_client, session}`. `user_agent` is what the browser said about itself, kept
  trimmed to tell the sessions of a person apart (AUTH16); no address is kept.
  """
  @spec build(UserId.t(), String.t(), DateTime.t(), String.t() | nil) :: {String.t(), t()}
  def build(%UserId{} = user_id, context, %DateTime{} = now, user_agent \\ nil) do
    raw = :crypto.strong_rand_bytes(32)

    session = %__MODULE__{
      token_hash: :crypto.hash(:sha256, raw),
      user_id: UserId.value(user_id),
      context: context,
      inserted_at: now,
      user_agent: agent(user_agent)
    }

    {Base.url_encode64(raw, padding: false), session}
  end

  defp agent(value) when is_binary(value) do
    case value |> String.slice(0, @max_agent) |> String.trim() do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp agent(_value), do: nil

  @doc "What a screen may call a session without handing out its token: its hash, url-encoded."
  @spec id(t()) :: String.t()
  def id(%__MODULE__{token_hash: hash}), do: Base.url_encode64(hash, padding: false)

  @doc "The hash an `id/1` stands for, or `:error`."
  @spec hash_of_id(term()) :: {:ok, binary()} | :error
  def hash_of_id(id) when is_binary(id) do
    case Base.url_decode64(id, padding: false) do
      {:ok, hash} when byte_size(hash) == 32 -> {:ok, hash}
      _ -> :error
    end
  end

  def hash_of_id(_id), do: :error

  @doc "Hash of a client token, or `:error` if it is not one of ours."
  @spec hash(term()) :: {:ok, binary()} | :error
  def hash(token) when is_binary(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, raw} when byte_size(raw) == 32 -> {:ok, :crypto.hash(:sha256, raw)}
      _ -> :error
    end
  end

  def hash(_token), do: :error
end
