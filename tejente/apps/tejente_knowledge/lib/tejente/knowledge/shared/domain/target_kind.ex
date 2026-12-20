defmodule Tejente.Knowledge.Shared.Domain.TargetKind do
  @moduledoc "Ids carry their kind as a prefix (`claim_…`, `gap_…`, `dispute_…`, `skillv_…`, `pointer_…`, `ptrr_…`, `areq_…`, `wfv_…`; ADR-005, ADR-058, ADR-061, ADR-069, ADR-080)."

  @type t ::
          :claim
          | :gap
          | :dispute
          | :skill_version
          | :pointer
          | :pointer_revision
          | :access_request
          | :workflow_version

  @prefixes %{
    "claim" => :claim,
    "gap" => :gap,
    "dispute" => :dispute,
    "skillv" => :skill_version,
    "pointer" => :pointer,
    "ptrr" => :pointer_revision,
    "areq" => :access_request,
    "wfv" => :workflow_version
  }

  @spec kind_of(String.t()) :: t() | nil
  def kind_of(id) when is_binary(id), do: @prefixes[id |> String.split("_") |> hd()]

  @doc "SHA-256 fingerprint, `\"sha256:<hex>\"`."
  @spec fingerprint(iodata()) :: String.t()
  def fingerprint(data), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, data), case: :lower)
end
