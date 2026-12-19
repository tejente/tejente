defmodule Tejente.Knowledge.Ingest.Domain.ImportJob do
  @moduledoc "Background work of `ingest` (ADR-015)."
  defstruct [
    :id,
    :area,
    :actor,
    :location,
    :vault_ref,
    :document_id,
    :document_version,
    :media_type,
    :effective_date,
    :link_to,
    :official,
    :document_fingerprint,
    :segments,
    :pre_extracted,
    # Links suggested between the claims of this import (IN13): `%{from, to, type, confidence,
    # reason}` with the `ref` of each proposal. They become edges when the second end is approved.
    :links,
    :error,
    :created_at,
    :finished_at,
    mode: :once,
    status: :pending,
    context: [],
    next_segment: 0,
    counts: %{
      proposed: 0,
      duplicates: 0,
      updates: 0,
      deviated: 0,
      dropped: 0,
      phrasings: 0,
      links_suggested: 0,
      links_dropped: 0
    },
    attempts: 0
  ]

  @type t :: %__MODULE__{}
end
