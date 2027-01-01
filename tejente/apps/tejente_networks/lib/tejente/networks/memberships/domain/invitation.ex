defmodule Tejente.Networks.Memberships.Domain.Invitation do
  @moduledoc """
  An invitation to join a network (IV1): single use, 7 days, a token shown once (only its SHA-256 is
  stored, as API keys). It carries who the person will be there (actor name, kind, roles, admin) and the
  e-mail it was sent to; the e-mail gives no access by itself, the link does. Expired is `pending` with
  `expires_at` in the past (never stored). Every refusal (unknown, expired, used, revoked) looks the same.
  """
  alias Tejente.Networks.Shared.Domain.Identity

  @enforce_keys [
    :id,
    :network_id,
    :email,
    :actor_id,
    :kind,
    :token_hash,
    :created_by,
    :expires_at
  ]
  defstruct [
    :id,
    :network_id,
    :email,
    :actor_id,
    :kind,
    :token_hash,
    :created_by,
    :expires_at,
    :accepted_by,
    roles: [],
    admin: false,
    status: :pending
  ]

  @type t :: %__MODULE__{}

  @days 7

  def days, do: @days

  @doc "A new pending invitation and its token (`inv_<prefix>_<secret>`); the token is not kept."
  @spec issue(map(), DateTime.t()) ::
          {:ok, t(), String.t()} | {:error, {:invalid, module(), atom()}}
  def issue(fields, now) do
    email = String.trim(fields[:email] || "")

    if Identity.email?(email) do
      {token, hash} = new_token()

      {:ok,
       %__MODULE__{
         id: "invitation_" <> random(8),
         network_id: fields.network_id,
         email: email,
         actor_id: fields.actor_id,
         kind: fields.kind,
         roles: fields[:roles] || [],
         admin: fields[:admin] == true,
         token_hash: hash,
         created_by: fields.created_by,
         expires_at: DateTime.add(now, @days * 86_400)
       }, token}
    else
      {:error, {:invalid, __MODULE__, :email}}
    end
  end

  @doc "Replaces the token (resend): the previous link stops working."
  @spec reissue(t(), DateTime.t()) :: {t(), String.t()}
  def reissue(%__MODULE__{} = i, now) do
    {token, hash} = new_token()

    {%{i | token_hash: hash, expires_at: DateTime.add(now, @days * 86_400), status: :pending},
     token}
  end

  @spec hash(String.t()) :: String.t()
  def hash(token), do: :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)

  @doc "Whether the invitation can still be accepted."
  @spec open?(t(), DateTime.t()) :: boolean()
  def open?(%__MODULE__{status: :pending, expires_at: expires_at}, now),
    do: DateTime.compare(expires_at, now) == :gt

  def open?(%__MODULE__{}, _now), do: false

  @doc "Display state: `:pending | :expired | :accepted | :revoked`."
  @spec state(t(), DateTime.t()) :: atom()
  def state(%__MODULE__{status: :pending} = i, now),
    do: if(open?(i, now), do: :pending, else: :expired)

  def state(%__MODULE__{status: status}, _now), do: status

  defp new_token do
    token = "inv_" <> random(6) <> "_" <> random(24)
    {token, hash(token)}
  end

  defp random(bytes), do: :crypto.strong_rand_bytes(bytes) |> Base.url_encode64(padding: false)
end
