defmodule Tejente.Knowledge.Secrets.Domain.Secret do
  @moduledoc """
  A one-time secret (OS1-OS3): what the server keeps of a text its sender's browser encrypted. It holds the
  ciphertext and its IV only while it is pending, the SHA-256 of the link token and never the token, and no
  key at all. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  # 10 KB of text, and the tag AES-GCM appends
  @max_text_bytes 10_240
  @tag_bytes 16
  @iv_bytes 12
  @max_subject 200
  # characters are counted as a person sees them, and one can carry any number of combining marks
  @max_subject_bytes 800
  @max_email 254
  @default_ttl 86_400
  @min_ttl 60
  @max_ttl 7 * 86_400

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
    :closed_at,
    channel: "web",
    state: :pending
  ]

  @type state :: :pending | :collected | :cancelled | :expired
  @type t :: %__MODULE__{}

  def max_text_bytes, do: @max_text_bytes
  def max_subject, do: @max_subject
  def default_ttl, do: @default_ttl
  def max_ttl, do: @max_ttl

  @doc "A new link token and its hash. 256 random bits: guessing one is not a risk to limit."
  @spec new_token() :: {String.t(), binary()}
  def new_token do
    token = 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    {token, hash_token(token)}
  end

  @spec hash_token(String.t()) :: binary()
  def hash_token(token) when is_binary(token), do: :crypto.hash(:sha256, token)

  @doc "Whether it can still be collected at `now`."
  @spec pending?(t(), DateTime.t()) :: boolean()
  def pending?(%__MODULE__{state: :pending, expires_at: at}, now),
    do: DateTime.compare(at, now) == :gt

  def pending?(_secret, _now), do: false

  @doc "The state to show: a pending secret past its date has expired, swept or not."
  @spec state(t(), DateTime.t()) :: state()
  def state(%__MODULE__{state: :pending} = s, now),
    do: if(pending?(s, now), do: :pending, else: :expired)

  def state(%__MODULE__{state: state}, _now), do: state

  @doc "Whether the pickup asks for a PIN: the sender named who it is for."
  def pin_required?(%__MODULE__{recipient_email: email}), do: email != nil

  @doc """
  The validated content of a new secret: `subject`, `ciphertext`, `iv`, `ttl_seconds` (nil: 24 h) and, with
  `mail?`, `recipient_email`. Without mail no address is kept.
  """
  @spec content(map()) :: {:ok, map()} | {:error, DomainError.t()}
  def content(input) do
    with {:ok, subject} <- subject(input[:subject]),
         :ok <- encrypted(input[:ciphertext], input[:iv]),
         {:ok, ttl} <- lifetime(input[:ttl_seconds]),
         {:ok, email} <- recipient(input[:mail?], input[:recipient_email]) do
      {:ok,
       %{
         subject: subject,
         ciphertext: input.ciphertext,
         iv: input.iv,
         ttl_seconds: ttl,
         recipient_email: email
       }}
    end
  end

  @doc "The subject, on one line: it is shown next to who wrote it, and never as more than text."
  @spec subject(term()) :: {:ok, String.t()} | {:error, DomainError.t()}
  def subject(value) when is_binary(value) do
    with true <- String.valid?(value),
         line = value |> String.replace(~r/[\p{C}\s]+/u, " ") |> String.trim(),
         true <- line != "" and byte_size(line) <= @max_subject_bytes,
         true <- String.length(line) <= @max_subject do
      {:ok, line}
    else
      _ -> invalid("The subject is required and takes at most #{@max_subject} characters")
    end
  end

  def subject(_value), do: invalid("The subject is required")

  defp encrypted(ciphertext, iv)
       when is_binary(ciphertext) and is_binary(iv) and byte_size(iv) == @iv_bytes and
              byte_size(ciphertext) > @tag_bytes and
              byte_size(ciphertext) <= @max_text_bytes + @tag_bytes,
       do: :ok

  defp encrypted(_ciphertext, _iv),
    do: invalid("The content must be encrypted text of at most #{@max_text_bytes} bytes")

  @doc "The lifetime in seconds: 24 hours when none is given, at most 7 days."
  @spec lifetime(term()) :: {:ok, pos_integer()} | {:error, DomainError.t()}
  def lifetime(nil), do: {:ok, @default_ttl}

  def lifetime(seconds)
      when is_integer(seconds) and seconds >= @min_ttl and seconds <= @max_ttl,
      do: {:ok, seconds}

  def lifetime(_other), do: invalid("A secret lasts at most 7 days")

  @doc "An e-mail address in lower case, or an error."
  @spec email(term()) :: {:ok, String.t()} | {:error, DomainError.t()}
  def email(value) when is_binary(value) do
    email = value |> String.trim() |> String.downcase()

    if String.valid?(value) and byte_size(email) <= @max_email and
         Regex.match?(~r/\A[^\s@,;<>"]+@[^\s@,;<>"]+\.[^\s@,;<>"]+\z/u, email),
       do: {:ok, email},
       else: invalid_email()
  end

  def email(_value), do: invalid_email()

  defp invalid_email, do: invalid("Write the e-mail of the other person")

  defp recipient(true, value), do: email(value)
  defp recipient(_mail?, _value), do: {:ok, nil}

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
