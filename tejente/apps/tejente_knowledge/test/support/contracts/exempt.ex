defmodule Tejente.Knowledge.Test.Contracts.Exempt do
  @moduledoc """
  The callbacks the contract suite does not call, each with its reason (CT1, CT4, ADR-095).

  `good` entries are not data stores and stay. `pending` entries, none now, would name the sprint that covers
  them and leave in the commit that adds the contract: the guard fails on an entry the suite already covers.
  """

  defp entry(port, funs, reason, pending \\ nil),
    do: %{port: port, funs: funs, reason: reason, pending: pending}

  @doc "Every exempt entry."
  def all, do: good() ++ pending()

  def good do
    [
      entry(
        :case_opener,
        ~w(cancel_untouched closed open untouched?)a,
        "opening the case of a submission is domain logic shared by both adapter sets, not a data store (the same module in both)"
      ),
      entry(
        :closing,
        ~w(advance after_close asks blocked check! check_block! record)a,
        "case closing is domain logic shared by both adapter sets, not a data store (the same module in both)"
      ),
      entry(
        :destinations,
        ~w(areas purge)a,
        "destination purging is domain logic shared by both adapter sets, not a data store (the same module in both)"
      ),
      entry(
        :exports,
        ~w(pending)a,
        "what the background process finds across every network, which an in-memory world of one scope cannot answer; the web tests of the export run a whole round on Postgres"
      ),
      entry(
        :import_data,
        ~w(check collections destroy held insert open opened reserve set_indexing take)a,
        "the lines of a package written into the database's own tables under a fence: there is no in-memory form of it; the web tests of the import cover it on Postgres"
      ),
      entry(
        :package_rows,
        ~w(collections reduce)a,
        "the rows of the database's own tables as the lines of a package, from one snapshot: there is no in-memory form of it; the web tests of the export cover it on Postgres"
      )
    ]
  end

  def pending, do: []
end
