defmodule Tejente.Knowledge.Forms.Domain.FormStore do
  @moduledoc """
  Forms, their versions, their submissions and what each form got sent each day (FM). Reads with a `Tx` lock
  the rows (ADR-017). The data of a submission is kept apart from the rest, so that removing it leaves no
  copy of it.
  """
  alias Tejente.Knowledge.Forms.Domain.{Form, FormLink, FormVersion, Submission}
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type filter :: %{
          optional(:areas) => [String.t()] | nil,
          optional(:states) => [atom()] | nil,
          optional(:ids) => [String.t()] | nil
        }

  @typedoc "`before` is the position to go on after; `since` and `until` are both included."
  @type page :: %{
          required(:form_id) => String.t(),
          required(:limit) => pos_integer(),
          optional(:states) => [atom()] | nil,
          optional(:origin) => atom() | nil,
          optional(:link) => String.t() | nil,
          optional(:since) => DateTime.t() | nil,
          optional(:until) => DateTime.t() | nil,
          optional(:before) => pos_integer() | nil
        }

  @typedoc "How many a form got in one day and which of its two notices went out."
  @type day :: %{sent: non_neg_integer(), told_near: boolean(), told_full: boolean()}

  @callback get(Tx.reader(), id :: String.t()) :: Form.t() | nil

  @doc "Forms matching the filter (`nil` = every one), in creation order."
  @callback list(Tx.reader(), filter()) :: [Form.t()]

  @doc "Stores or replaces the form. An area holds one published or paused form at most."
  @callback save(Tx.t(), Form.t()) :: :ok

  @callback get_version(Tx.reader(), form_id :: String.t(), number :: pos_integer()) ::
              FormVersion.t() | nil

  @doc "Every version of the form, by number."
  @callback versions(Tx.reader(), form_id :: String.t()) :: [FormVersion.t()]

  @callback save_version(Tx.t(), FormVersion.t()) :: :ok

  @callback get_submission(Tx.reader(), id :: String.t()) :: Submission.t() | nil

  @doc "The submission that opened the case, or nil."
  @callback submission_of_case(Tx.reader(), case_id :: String.t()) :: Submission.t() | nil

  @doc "Whether a case of the form already has that code in its name."
  @callback code_taken?(Tx.reader(), form_id :: String.t(), code :: String.t()) :: boolean()

  @doc "Submissions of a form, newest first, each with its position."
  @callback list_submissions(Tx.reader(), page()) :: [
              %{seq: pos_integer(), submission: Submission.t()}
            ]

  @doc "Stores or replaces the submission. Without data, none of it stays."
  @callback save_submission(Tx.t(), Submission.t()) :: :ok

  @doc "How many submissions of the forms of an area still hold their data, in any state (FM75)."
  @callback count_held(Tx.reader(), area :: String.t()) :: non_neg_integer()

  @doc "By form with submissions `received`, of the areas and ids given: how many and since when."
  @callback waiting(Tx.reader(), filter()) :: [
              %{form_id: String.t(), area: String.t(), count: pos_integer(), since: DateTime.t()}
            ]

  @doc "Spam marked at `marked_by` or before that still has its data, oldest first, at most 500."
  @callback unpurged_spam(Tx.reader(), marked_by :: DateTime.t()) :: [Submission.t()]

  @callback day(Tx.reader(), form_id :: String.t(), Date.t()) :: day()
  @callback save_day(Tx.t(), form_id :: String.t(), Date.t(), day()) :: :ok

  @callback get_link(Tx.reader(), id :: String.t()) :: FormLink.t() | nil

  @doc "The open link whose token has that hash, or nil."
  @callback find_link(Tx.reader(), token_hash :: binary()) :: FormLink.t() | nil

  @doc "Every open link of the form, in creation order."
  @callback list_links(Tx.reader(), form_id :: String.t()) :: [FormLink.t()]

  @doc "Stores or replaces the link. The hash of its token is only written the first time."
  @callback save_link(Tx.t(), FormLink.t()) :: :ok

  @doc "What one open link got in a day, counted apart from the day of its form (FM65)."
  @callback link_day(Tx.reader(), link_id :: String.t(), Date.t()) :: day()
  @callback save_link_day(Tx.t(), link_id :: String.t(), Date.t(), day()) :: :ok

  @doc "`link_day/3` of several links at once, by id; a link that got nothing that day is left out."
  @callback link_days(Tx.reader(), link_ids :: [String.t()], Date.t()) :: %{String.t() => day()}
end
