defmodule Tejente.Knowledge.Claims.Domain.ClaimStore do
  @moduledoc """
  Claims and their temporal projection `claim_states` (ADR-011).
  `save/2` also appends the snapshot to `claim_states` in the same transaction.
  Reads with a `Tx` lock the rows they return (ADR-017).
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type claim :: Tejente.Knowledge.Claims.Domain.Claim.t()
  @type filter :: %{
          optional(:area) => String.t(),
          optional(:states) => [atom()],
          optional(:expiring_before) => DateTime.t(),
          # expired, or with an end at or before this instant
          optional(:ended_by) => DateTime.t(),
          optional(:source_location) => String.t(),
          # its source keeps this content of the vault
          optional(:vault_ref) => String.t()
        }

  @doc "The claim, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: claim() | nil

  @doc "The ids of the claims in any of `states`, in the order of their first save."
  @callback ids(Tx.reader(), states :: [atom()]) :: [String.t()]

  @doc "Claims in the order of `ids`, unknown ids skipped."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [claim()]

  @doc """
  How many of `ids` there are by area, visibility and owner, so a read can count what a member
  sees without loading the claims (MG12). Ids that are not claims are left out.
  """
  @callback count_by_access(Tx.reader(), ids :: [String.t()]) :: [
              %{area: String.t(), visibility: String.t(), owner: String.t(), count: pos_integer()}
            ]

  @doc """
  How many claims each area holds in each of `states`, sorted by area and state, so a read can
  count an area without loading what is in it (MG12). Areas of their own: sub-areas are not added up.
  """
  @callback count_by_area(Tx.reader(), states :: [atom()]) :: [
              %{area: String.t(), state: atom(), count: pos_integer()}
            ]

  @typedoc """
  The claims of one area that share a tag (`nil` without tags, or when not splitting by tag) and a
  visibility, with how many there are in each state.
  """
  @type group_count :: %{
          area: String.t(),
          tag: String.t() | nil,
          visibility: String.t(),
          count: pos_integer(),
          counts_by_state: %{atom() => pos_integer()}
        }

  @doc """
  The claims of `areas` by area and visibility, and by tag when `by` is `:tag`, sorted by area, tag
  and visibility, so a read can count the groups of an area without loading claims (MG3, MG12). A
  claim counts in each of its tags; `areas` are areas of their own: sub-areas are not added up.
  """
  @callback count_by_group(Tx.reader(), areas :: [String.t()], by :: :area | :tag) :: [
              group_count()
            ]

  @doc """
  The claims of `areas` in one of `states` that have `tag` (`nil`: that have no tag; `:any`: all),
  sorted by id, with what decides who sees them and their state: who is in a group of an area,
  without loading them (MG4, MG12).
  """
  @callback members(
              Tx.reader(),
              areas :: [String.t()],
              tag :: String.t() | nil | :any,
              states :: [atom()]
            ) ::
              [%{id: String.t(), area: String.t(), visibility: String.t(), state: atom()}]

  @doc """
  The area and visibility of the claims among `ids` (unknown ids and external nodes skipped), in no
  order: what decides who sees them, without loading them (MG5).
  """
  @callback facets(Tx.reader(), ids :: [String.t()]) ::
              [%{id: String.t(), area: String.t(), visibility: String.t()}]

  @doc "Claims in the order they were first saved, filtered."
  @callback list(Tx.reader(), filter()) :: [claim()]

  @doc "Stores the claim and its snapshot."
  @callback save(Tx.t(), claim()) :: :ok

  @doc "The claim as it was at `at`, or nil."
  @callback get_at(Scope.t(), id :: String.t(), at :: DateTime.t()) :: claim() | nil

  @doc "Every claim of `area` as it was at `at`."
  @callback list_at(Scope.t(), area :: String.t(), at :: DateTime.t()) :: [claim()]
end
