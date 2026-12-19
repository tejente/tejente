defmodule Tejente.Knowledge.Shared.Domain.Notices do
  @moduledoc "Human-readable explanations of why a claim is not plainly active."
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause

  @what_happened %{
    change: "changed",
    archive: "was archived",
    expiry: "expired",
    dispute: "is disputed",
    source_changed: "has a changed source"
  }

  @spec what_happened(SuspicionCause.origin()) :: String.t()
  def what_happened(origin), do: Map.fetch!(@what_happened, origin)

  @spec describe_cause(SuspicionCause.t()) :: String.t()
  def describe_cause(%SuspicionCause{} = c) do
    ref = if c.ref && c.origin == :change, do: " (#{c.ref})", else: ""
    "depends on #{c.root}, which #{what_happened(c.origin)}#{ref}"
  end
end
