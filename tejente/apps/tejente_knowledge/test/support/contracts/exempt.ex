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
        :phase_signer,
        ~w(mac)a,
        "signing the code of a phase holds no data: one module in both adapter sets (PhaseSigner)"
      )
    ]
  end

  def pending, do: []
end
