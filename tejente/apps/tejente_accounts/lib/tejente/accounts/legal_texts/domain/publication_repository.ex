defmodule Tejente.Accounts.LegalTexts.Domain.PublicationRepository do
  @moduledoc "The publications of the legal texts (LT2): they are only added."
  alias Tejente.Accounts.LegalTexts.Domain.Publication

  @type summary :: %{number: pos_integer(), published_by: String.t(), published_at: DateTime.t()}

  @doc "The one in force, or nil while nothing was published."
  @callback latest() :: Publication.t() | nil
  @callback find(pos_integer()) :: Publication.t() | nil
  @doc "Every publication without its texts, the newest first."
  @callback history() :: [summary()]
  @doc "`{:error, :taken}` when there is already one with that number, also when it is written at the same time."
  @callback insert(Publication.t()) :: :ok | {:error, :taken}
end
