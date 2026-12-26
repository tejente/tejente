defmodule Tejente.Knowledge.Secrets.Domain.SecretStore do
  @moduledoc """
  One-time secrets, their PINs and their audit (ADR-103), of one network. Writes take a `Tx`; reading with one
  locks the rows. `take/3` is what makes a secret readable once: a single atomic statement decides who gets the
  content and deletes it.
  """
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type id :: String.t()

  @typedoc "A PIN as stored: its hash, never the PIN."
  @type pin :: %{
          id: id(),
          secret_id: id(),
          email: String.t(),
          ip_hash: String.t() | nil,
          salt: binary(),
          pin_hash: binary(),
          expires_at: DateTime.t(),
          inserted_at: DateTime.t()
        }

  @typedoc """
  A line of the audit, of a sent secret (`:send`) or a requested one (`:request`). It never holds content,
  token or PIN. The depositor is known only in the line of a paste.
  """
  @type entry :: %{
          id: id(),
          secret_id: id(),
          owner: String.t(),
          kind: :send | :request,
          action:
            :created
            | :requested
            | :opened
            | :pin_failed
            | :pasted
            | :collected
            | :cancelled
            | :expired,
          actor: String.t() | nil,
          channel: String.t(),
          recipient_email: String.t() | nil,
          subject: String.t(),
          depositor_email: String.t() | nil,
          depositor_verified: boolean() | nil,
          at: DateTime.t()
        }

  @callback insert(Tx.t(), Secret.t()) :: :ok
  @callback get(Tx.reader(), id()) :: Secret.t() | nil
  @doc "The pending, unexpired secret of a token hash."
  @callback find(Tx.reader(), token_hash :: binary(), now :: DateTime.t()) :: Secret.t() | nil
  @doc "Those of a sender, newest first."
  @callback list(Tx.reader(), owner :: String.t()) :: [Secret.t()]
  @doc "The pending ones whose date is reached."
  @callback due(Tx.reader(), now :: DateTime.t()) :: [Secret.t()]

  @doc "Gives the content of a pending, unexpired secret to one caller only, and deletes it."
  @callback take(Tx.t(), id(), now :: DateTime.t()) ::
              {:ok, %{ciphertext: binary(), iv: binary()}} | :gone

  @doc "Destroys the content of a pending secret: `:cancelled` before its date, `:expired` from it on."
  @callback close(Tx.t(), id(), :cancelled | :expired, now :: DateTime.t()) :: :ok | :gone

  @doc "Keeps a PIN; the earlier ones of its secret stop working."
  @callback add_pin(Tx.t(), pin()) :: :ok

  @doc "PINs asked for since `since`: of a secret, to an address or from an IP."
  @callback count_pins(
              Tx.reader(),
              :secret | :email | :ip,
              String.t(),
              since :: DateTime.t()
            ) :: non_neg_integer()

  @doc "Takes one of the attempts of the live PIN of a secret, atomically; `:error` when it has none."
  @callback claim_attempt(Tx.t(), secret_id :: id(), now :: DateTime.t(), max :: pos_integer()) ::
              {:ok, %{id: id(), salt: binary(), pin_hash: binary()}} | :error

  @callback use_pin(Tx.t(), id(), now :: DateTime.t()) :: :ok
  @doc "Removes the PINs older than `before` whose secret is no longer pending, nor request waiting."
  @callback purge_pins(Tx.t(), before :: DateTime.t()) :: :ok

  @callback log(Tx.t(), entry()) :: :ok
  @typedoc "Whose lines: everything, or what hangs from the secrets of one sender."
  @type filter :: :all | {:owner, String.t()}

  @typedoc "A page of the audit: at most `limit` lines, those after the line at `{at, id}` when given."
  @type page :: %{limit: pos_integer(), before: {DateTime.t(), id()} | nil}

  @doc "Newest first, and by id among those of one instant, so a cursor loses and repeats none."
  @callback audit(Tx.reader(), filter(), page()) :: [entry()]
  @doc "How many lines there are for `filter`."
  @callback audit_total(Tx.reader(), filter()) :: non_neg_integer()
  @doc "How many lines of `action` a secret has."
  @callback count_audit(Tx.reader(), secret_id :: id(), action :: atom()) :: non_neg_integer()
end
