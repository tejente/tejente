defmodule Tejente.Knowledge.Entities.Domain.EntityStore do
  @moduledoc "Entities and the types an area declares (ADR-060). Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type entity :: Tejente.Knowledge.Entities.Domain.Entity.t()
  @type type :: Tejente.Knowledge.Entities.Domain.EntityType.t()

  @doc "The entity, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: entity() | nil

  @doc "The entities among `ids` that exist, in no particular order (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [entity()]

  @doc "The area of each entity among `ids` that exists, without loading it (PF34)."
  @callback areas_of(Tx.reader(), ids :: [String.t()]) :: %{String.t() => String.t()}

  @doc "The entity of `area` and `type` whose external identifier is exactly `external_id`, or nil."
  @callback find_by_external_id(
              Tx.reader(),
              area :: String.t(),
              type :: String.t(),
              external_id :: String.t()
            ) :: entity() | nil

  @doc "Entities of the given areas (`nil` = every area) and type (`nil` = every type), in creation order."
  @callback list(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:type) => String.t() | nil
            }) :: [entity()]

  @doc "How many entities of `area` have the type called `type`."
  @callback count_of_type(Tx.reader(), area :: String.t(), type :: String.t()) ::
              non_neg_integer()

  @doc "Stores or replaces the entity (and the names it is called by, which a merged entity has none of)."
  @callback save(Tx.t(), entity()) :: :ok

  @doc """
  The entities called by any of `keys` (folded words, see `Entity.names/1`): their name, an alias or their
  external identifier. One indexed read; the keys are not a pattern.
  """
  @callback find_by_names(Tx.reader(), keys :: [String.t()]) :: [entity()]

  @doc "What hangs on the entity: `%{type, target_id}`, in the order they were added."
  @callback links(Tx.reader(), entity_id :: String.t()) :: [
              %{type: :claim | :work | :gap, target_id: String.t()}
            ]

  @doc "Adds the link; the same link twice is one (`:exists`)."
  @callback add_link(Tx.t(), entity_id :: String.t(), type :: atom(), target_id :: String.t()) ::
              :added | :exists

  @doc "Removes the link (`:missing` when it was not there)."
  @callback remove_link(Tx.t(), entity_id :: String.t(), type :: atom(), target_id :: String.t()) ::
              :removed | :missing

  @doc "Removes every link of the entity."
  @callback remove_links(Tx.t(), entity_id :: String.t()) :: :ok

  @doc "The type of `area` called `name` (ignoring case and accents), or nil."
  @callback get_type(Tx.reader(), area :: String.t(), name :: String.t()) :: type() | nil

  @doc "Types of the given areas (`nil` = every area), in declaration order."
  @callback list_types(Tx.reader(), %{optional(:areas) => [String.t()] | nil}) :: [type()]

  @doc "Stores the type."
  @callback save_type(Tx.t(), type()) :: :ok

  @doc "Removes the type called `name` of `area`."
  @callback delete_type(Tx.t(), area :: String.t(), name :: String.t()) :: :ok

  @doc "Removes the entity and the names it is called by. Its links, its history and its types stay as they are."
  @callback delete(Tx.t(), id :: String.t()) :: :ok

  @doc "The ids of the entities a claim, work or gap hangs on, in the order they were linked."
  @callback entities_of(Tx.reader(), type :: atom(), target_id :: String.t()) :: [String.t()]

  @doc """
  How many entities (not redirections of merged ones) each type has in each of `areas` (`nil` = every area),
  sorted by area and type: the catalog, without loading entities.
  """
  @callback counts(Tx.reader(), areas :: [String.t()] | nil) :: [
              %{area: String.t(), type: String.t(), count: pos_integer()}
            ]

  @doc "Stores the tombstone of a deleted entity (it is never changed afterwards)."
  @callback save_tombstone(Tx.t(), Tejente.Knowledge.Entities.Domain.EntityTombstone.t()) :: :ok

  @doc "The tombstone of the entity `id`, or nil."
  @callback get_tombstone(Tx.reader(), id :: String.t()) ::
              Tejente.Knowledge.Entities.Domain.EntityTombstone.t() | nil

  @doc "Tombstones of the given areas (`nil` = every area), in deletion order."
  @callback list_tombstones(Tx.reader(), areas :: [String.t()] | nil) :: [
              Tejente.Knowledge.Entities.Domain.EntityTombstone.t()
            ]
end
