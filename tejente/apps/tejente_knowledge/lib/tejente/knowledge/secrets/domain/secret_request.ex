defmodule Tejente.Knowledge.Secrets.Domain.SecretRequest do
  @moduledoc """
  A requested secret (OS21-OS27, ADR-104): somebody asks for a text, whoever holds the paste link writes it
  once and only the requester reads it. The server encrypts it, so unlike a sent one it can read it. It holds
  the SHA-256 of the paste token while it waits and the ciphertext and IV once pasted; closed, neither. Pure.
  """
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :owner, :owner_user_id, :subject, :created_at, :expires_at]
  defstruct [
    :id,
    :owner,
    :owner_user_id,
    :subject,
    :created_at,
    :expires_at,
    :recipient_email,
    :token_hash,
    :ciphertext,
    :iv,
    :pasted_at,
    :closed_at,
    pin_required: false,
    channel: "web",
    state: :waiting
  ]

  @type state :: :waiting | :pasted | :revealed | :cancelled | :expired
  @type t :: %__MODULE__{}

  @doc """
  The validated content of a new request: `subject`, `ttl_seconds` (nil: 24 h) and `recipient_email`, the
  address of who is asked. With `mail?` it is required and gets the PIN; without, it is optional, kept as
  what the requester named and never verified.
  """
  @spec content(map()) :: {:ok, map()} | {:error, DomainError.t()}
  def content(input) do
    with {:ok, subject} <- Secret.subject(input[:subject]),
         {:ok, ttl} <- Secret.lifetime(input[:ttl_seconds]),
         {:ok, email} <- named(input[:mail?] == true, input[:recipient_email]) do
      {:ok,
       %{
         subject: subject,
         ttl_seconds: ttl,
         recipient_email: email,
         pin_required: input[:mail?] == true
       }}
    end
  end

  defp named(false, blank) when blank in [nil, ""], do: {:ok, nil}
  defp named(_mail?, value), do: Secret.email(value)

  @doc "The text somebody pastes: UTF-8, not empty, at most 10 KB. The error never holds it."
  @spec text(term()) :: {:ok, String.t()} | {:error, DomainError.t()}
  def text(value) do
    if is_binary(value) and value != "" and byte_size(value) <= Secret.max_text_bytes() and
         String.valid?(value),
       do: {:ok, value},
       else:
         {:error,
          DomainError.new(
            :invalid_input,
            "The secret must be text of at most #{Secret.max_text_bytes()} bytes"
          )}
  end

  @doc "Whether it is still open at `now`: waiting to be pasted or to be read."
  @spec live?(t(), DateTime.t()) :: boolean()
  def live?(%__MODULE__{state: state, expires_at: at}, now) when state in [:waiting, :pasted],
    do: DateTime.compare(at, now) == :gt

  def live?(_request, _now), do: false

  @doc "The state to show: an open request past its date has expired, swept or not."
  @spec state(t(), DateTime.t()) :: state()
  def state(%__MODULE__{state: state} = r, now) when state in [:waiting, :pasted],
    do: if(live?(r, now), do: state, else: :expired)

  def state(%__MODULE__{state: state}, _now), do: state
end
