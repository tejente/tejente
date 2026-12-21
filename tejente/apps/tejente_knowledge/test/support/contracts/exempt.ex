defmodule Tejente.Knowledge.Test.Contracts.Exempt do
  @moduledoc """
  The callbacks the contract suite does not call, each with its reason (CT1, CT4, ADR-095).

  `good` entries are not data stores and stay. `pending` entries name the sprint that covers them and remove
  them in the commit that adds the contract: the guard fails on an entry the suite already covers.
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
      )
    ]
  end

  def pending do
    s76 = "SPRINT-076"
    s77 = "SPRINT-077"
    s78 = "SPRINT-078"

    [
      entry(
        :trays,
        ~w(changes delete drop_changes get items lag list lock mark_stale note put request stats)a,
        "tray store contract",
        s76
      ),
      entry(:work, ~w(get get_many list)a, "work store contract", s76),
      entry(:handoffs, ~w(delete get list save)a, "handoff store contract", s76),
      entry(
        :access_requests,
        ~w(get_grant get_request list_grants list_requests save_grant save_request)a,
        "access store contract",
        s76
      ),
      entry(:documents, ~w(get get_many list save)a, "document store contract", s76),
      entry(
        :access,
        ~w(actors can_audit? can_decide? can_see? door? level resolve role?)a,
        "access control contract",
        s76
      ),
      entry(:areas, ~w(get tree)a, "area registry contract", s76),
      entry(
        :skills,
        ~w(delete_refusal find get get_install get_refusal get_version installs installs_of list list_versions save save_install save_refusal save_version system versions)a,
        "skill store contract",
        s77
      ),
      entry(
        :pointers,
        ~w(delete_link get get_revision links_from links_of list list_revisions put_link revisions save save_revision)a,
        "pointer store contract",
        s77
      ),
      entry(
        :workflows,
        ~w(get get_version list list_versions save save_version versions)a,
        "workflow store contract",
        s77
      ),
      entry(:cases, ~w(get list save)a, "case store contract", s77),
      entry(
        :fragments,
        ~w(by_vector_ids claims_of delete_document get_many link linked list_document list_version save_all)a,
        "fragment store contract",
        s77
      ),
      entry(
        :entities,
        ~w(add_link count_of_type counts delete delete_type entities_of find_by_external_id find_by_names get get_tombstone get_type links list list_tombstones list_types remove_link remove_links save save_tombstone save_type)a,
        "entity store contract",
        s78
      ),
      entry(:purge, [:purge], "entity purge contract", s78),
      entry(:verdicts, [:get, :save], "answer verdicts contract", s78),
      entry(:ai_usage, ~w(cost_of record total)a, "AI usage contract", s78),
      entry(:network_status, ~w(active_networks record status)a, "network status contract", s78),
      entry(:network_data, [:purge], "network data contract", s78),
      entry(
        :events,
        ~w(head read_after recent)a,
        "the callbacks of the event store still missing",
        s78
      ),
      entry(:usage, [:activity], "the callbacks of the usage log still missing", s78),
      entry(
        :vectors,
        ~w(indexed remove_aliases set_area)a,
        "the callbacks of the vector index still missing",
        s78
      ),
      entry(
        :lexical,
        ~w(alias_questions alias_version remove_aliases set_area)a,
        "the callbacks of the lexical index still missing",
        s78
      )
    ]
  end
end
