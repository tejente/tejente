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
          # several areas at once; `[]` matches nothing, without a read
          optional(:areas) => [String.t()],
          optional(:states) => [atom()],
          optional(:expiring_before) => DateTime.t(),
          # expired, or with an end at or before this instant
          optional(:ended_by) => DateTime.t(),
          optional(:source_location) => String.t(),
          # its source keeps this content of the vault
          optional(:vault_ref) => String.t(),
          # it holds a suspicion cause of this dispute
          optional(:dispute) => String.t(),
          # it proposes a change or a move of this claim
          optional(:about) => String.t(),
          # this import proposed it
          optional(:import) => String.t()
        }

  @typedoc """
  What `list_rows/2` picks by; an absent key picks all. `areas` bounds what is read; `keep` names one claim
  returned also when the other keys leave it out, if it is in `areas` (the claim a page goes on from).
  """
  @type row_filter :: %{
          optional(:areas) => [String.t()],
          optional(:states) => [atom()],
          optional(:claim_type) => atom(),
          optional(:author) => String.t(),
          optional(:tag) => String.t(),
          # with no end; expired or ended before an instant; ending from an instant to another, both included
          optional(:ends) =>
            :never | {:ended, DateTime.t()} | {:within, DateTime.t(), DateTime.t()},
          # `valid_from`, both included: a claim without it passes neither
          optional(:from) => DateTime.t(),
          optional(:until) => DateTime.t(),
          optional(:keep) => String.t(),
          # load `text` and the location of `source` too
          optional(:words?) => boolean()
        }

  @doc "The claim, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: claim() | nil

  @doc "The ids of the claims in any of `states`, in the order of their first save."
  @callback ids(Tx.reader(), states :: [atom()]) :: [String.t()]

  @doc "Claims in the order of `ids`, unknown ids skipped."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [claim()]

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

  @doc """
  The claims that pass `filter` as light rows, in the order they were first saved: what a list reads of
  every claim before it loads those of its page (PF31). `areas: []` matches nothing, without a read.
  """
  @callback list_rows(Tx.reader(), row_filter()) ::
              [Tejente.Knowledge.Claims.Domain.ClaimRow.t()]

  @typedoc "Where a list by end goes on: what the last claim read was sorted by."
  @type expiry_cursor :: {DateTime.t(), term()}

  @doc """
  The claims of `areas` in any of `states` that end after `from`, soonest end first and ties in the order
  of their first save, at most `limit`, each with the cursor that goes on after it. `from` is an instant (a
  claim ending exactly then is left out) or a cursor given before (PF24).
  """
  @callback list_by_expiry(
              Tx.reader(),
              areas :: [String.t()],
              states :: [atom()],
              from :: DateTime.t() | expiry_cursor(),
              limit :: pos_integer()
            ) :: [{claim(), expiry_cursor()}]

  @doc "Stores the claim and its snapshot."
  @callback save(Tx.t(), claim()) :: :ok

  @doc "The claim as it was at `at`, or nil."
  @callback get_at(Scope.t(), id :: String.t(), at :: DateTime.t()) :: claim() | nil

  @doc "Every claim of `area` as it was at `at`."
  @callback list_at(Scope.t(), area :: String.t(), at :: DateTime.t()) :: [claim()]

  @typedoc """
  A claim saved after a date: where it is today, when it was last saved, and how it was then (`before`,
  nil when nothing of that date is kept) and is (`now`). Without `before`, `first` says how its first
  save was. No text of it: `same_text?` says whether what it states is the same.
  """
  @type change :: %{
          :id => String.t(),
          :area => String.t(),
          :visibility => String.t(),
          :at => DateTime.t(),
          :now => %{area: String.t(), visibility: String.t(), state: atom(), type: atom()},
          :before =>
            %{area: String.t(), visibility: String.t(), state: atom(), same_text?: boolean()}
            | nil,
          :margin => [
            %{
              at: DateTime.t(),
              area: String.t(),
              visibility: String.t(),
              state: atom(),
              same_text?: boolean()
            }
          ],
          optional(:first) => %{
            state: atom(),
            version: pos_integer(),
            valid_from: DateTime.t() | nil
          }
        }

  @doc """
  The claims, not the proposals of a change or a move, saved after `since` and, with `until`, no later than
  it: as they were at `since` against how they were at `until` (CH5). `margin` are the states saved after
  `since` and no later than `settled`, oldest first, one per instant: the last save of it (CH18).
  """
  @callback changes(
              Scope.t(),
              since :: DateTime.t(),
              until :: DateTime.t() | nil,
              settled :: DateTime.t()
            ) :: [change()]

  @doc """
  The states the claims of `wanted` had at their dates (CH19), with no text: of each claim one of each
  different state, dated as its latest, and `same_text?` against how it was at `until` (nil: as last saved).
  """
  @callback states_at(
              Scope.t(),
              wanted :: [{String.t(), DateTime.t()}],
              until :: DateTime.t() | nil
            ) :: %{String.t() => [map()]}

  @doc "Each claim of `wanted` as it was at its date, those with no save by then left out (CH18)."
  @callback snapshots_of(Scope.t(), wanted :: [{String.t(), DateTime.t()}]) :: %{
              String.t() => claim()
            }

  @doc "Each of `ids` as it was at `at` (nil: as last saved), those with no save by then left out."
  @callback snapshots_at(Scope.t(), ids :: [String.t()], at :: DateTime.t() | nil) :: %{
              String.t() => claim()
            }
end
