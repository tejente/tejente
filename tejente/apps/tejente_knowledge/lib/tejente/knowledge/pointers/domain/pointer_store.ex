defmodule Tejente.Knowledge.Pointers.Domain.PointerStore do
  @moduledoc "Pointers and their revisions (ADR-061). Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type pointer :: Tejente.Knowledge.Pointers.Domain.Pointer.t()
  @type revision :: Tejente.Knowledge.Pointers.Domain.PointerRevision.t()
  @type link :: Tejente.Knowledge.Pointers.Domain.PointerLink.t()
  @type from_type :: Tejente.Knowledge.Pointers.Domain.PointerLink.from_type()

  @doc "The pointer, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: pointer() | nil

  @doc "The pointers among `ids` that exist, in no particular order (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [pointer()]

  @doc """
  Pointers of the given areas (`nil` = every area), states (`nil` = every state) and destinations (the
  entities they point at; `nil` = any), in creation order.
  """
  @callback list(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil,
              optional(:destinations) => [String.t()] | nil
            }) :: [pointer()]

  @doc "A light row of each pointer of the given areas and states (`nil` = no filter), in no promised order (PF34)."
  @callback list_rows(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil
            }) :: [Tejente.Knowledge.Pointers.Domain.PointerRow.t()]

  @doc "Stores or replaces the pointer."
  @callback save(Tx.t(), pointer()) :: :ok

  @doc "The revision, or nil."
  @callback get_revision(Tx.reader(), id :: String.t()) :: revision() | nil

  @doc "The revisions of `ids`, unknown ids skipped, in no order (one read, for lists)."
  @callback get_revisions(Tx.reader(), ids :: [String.t()]) :: [revision()]

  @doc "Every revision of the pointer, in creation order."
  @callback revisions(Tx.reader(), pointer_id :: String.t()) :: [revision()]

  @doc "Every revision of any of the pointers, in creation order (one read, for lists)."
  @callback revisions_of(Tx.reader(), pointer_ids :: [String.t()]) :: [revision()]

  @doc "Revisions of the given areas (`nil` = every area) and states (`nil` = every state), in creation order."
  @callback list_revisions(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil
            }) :: [revision()]

  @doc "Stores or replaces the revision."
  @callback save_revision(Tx.t(), revision()) :: :ok

  @doc "The links of the pointer, in creation order."
  @callback links_of(Tx.reader(), pointer_id :: String.t()) :: [link()]

  @doc "The links of the given claims or entities, in creation order."
  @callback links_from(Tx.reader(), from_type(), from_ids :: [String.t()]) :: [link()]

  @doc "Stores the link, or replaces its note: one per pointer and origin, keeping its place."
  @callback put_link(Tx.t(), link()) :: :ok

  @doc "Takes the link away, if it is there."
  @callback delete_link(Tx.t(), pointer_id :: String.t(), from_type(), from_id :: String.t()) ::
              :ok
end
