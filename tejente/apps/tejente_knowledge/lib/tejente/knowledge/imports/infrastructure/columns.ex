defmodule Tejente.Knowledge.Imports.Infrastructure.Columns do
  @moduledoc """
  What each text column of a table that travels may hold (NI4): a closed list of values, or text somebody
  wrote or an id, which code reads as it is. A new text column is declared in one of the two, or a test fails.
  The values are those the code turns into atoms or matches on.
  """
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Forms.Domain.Form
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Skills.Domain.SkillVersion
  alias Tejente.Knowledge.Work.Domain.Work

  @edge_types ~w(depends_on uses applies translates)

  def edge_types, do: @edge_types

  @doc "`{table, column} => values` of the closed columns."
  @spec closed() :: %{{String.t(), String.t()} => [String.t()]}
  def closed do
    %{
      "access_grants.state" => ~w(active revoked expired),
      "access_requests.state" => ~w(pending approved rejected cancelled expired),
      "cases.state" => Case.states(),
      "claims.state" => Claim.states(),
      "documents.status" => ~w(active retired),
      "edges.type" => @edge_types,
      "entity_links.type" => ~w(claim work gap),
      "form_submissions.origin" => ~w(agent web link),
      "form_submissions.state" => ~w(received processed spam deleted),
      "forms.state" => Form.states(),
      "gaps.state" => ~w(predicted open proposed resolved closed),
      "import_jobs.status" => ~w(pending running done failed),
      "pointer_links.from_type" => ~w(claim entity),
      "pointer_revisions.state" => ~w(pending approved rejected),
      "pointers.health" => ~w(ok stale broken),
      "pointers.state" => Pointer.states(),
      "skill_versions.state" => SkillVersion.states(),
      "skills.kind" => ~w(area system),
      "work_items.state" => Work.states(),
      "workflow_versions.state" => ~w(pending approved rejected),
      "workflows.state" => ~w(proposed active rejected archived)
    }
    |> Map.new(fn {name, values} ->
      [table, column] = String.split(name, ".")
      {{"knowledge." <> table, column}, Enum.map(values, &to_string/1)}
    end)
  end

  # ids, names, areas and prose; `events.type` is matched, and an unknown one is ignored
  @free %{
    "access_grants" => ~w(id beneficiary),
    "access_requests" => ~w(id area requester),
    "cases" => ~w(id area workflow_id),
    "claim_fragments" => ~w(claim_id fragment_id excerpt),
    "claim_states" => ~w(id area),
    "claims" => ~w(id area source_location),
    "disputes" => ~w(id claim against),
    "document_fragments" => ~w(id document_id area text text_hash version_sha256 vector_id),
    "documents" => ~w(id area),
    "edges" => ~w(from_node to_node),
    "entities" => ~w(id area type external_id),
    "entity_links" => ~w(entity_id target_id),
    "entity_names" => ~w(entity_id key),
    "entity_tombstones" => ~w(id area),
    "entity_types" => ~w(area key),
    "events" => ~w(id type actor area stream),
    "external_systems" => ~w(id name confirmed_areas created_by),
    "form_submissions" => ~w(id form_id area case_id case_code link_id),
    "form_versions" => ~w(form_id),
    "forms" => ~w(id area),
    "gaps" => ~w(id area proposal),
    "guide_examples" => ~w(area),
    "handoffs" => ~w(id sender recipient),
    "import_jobs" => ~w(id),
    "onboarding_choices" => ~w(actor),
    "pointer_links" => ~w(pointer_id from_id use_note),
    "pointer_revisions" => ~w(id pointer_id area),
    "pointers" => ~w(id area destination verified_by broken_reason),
    "skill_versions" => ~w(id skill_id area),
    "skills" => ~w(id area name),
    "subscriptions" => ~w(id recipient claim area target_key),
    "work_dependencies" =>
      ~w(id work_id depends_on added_by removed_by freed_by added_reason removed_reason told_to),
    "work_items" => ~w(id area case_id phase role expected_time system),
    "work_notes" => ~w(id work_id author agent text removed_by),
    "workflow_follows" => ~w(id recipient workflow_id area),
    "workflow_versions" => ~w(id workflow_id area),
    "workflows" => ~w(id area)
  }

  @doc "`{table, column}` of the columns that hold any text."
  @spec free() :: MapSet.t()
  def free do
    for {table, columns} <- @free, column <- columns, into: MapSet.new() do
      {"knowledge." <> table, column}
    end
  end

  @doc "`:ok`, or why a closed column of `line` is refused."
  @spec check(String.t(), map()) :: :ok | {:error, String.t()}
  def check(table, line) do
    Enum.find_value(closed(), :ok, fn
      {{^table, column}, values} ->
        value = line[column]

        unless is_nil(value) or value in values,
          do: {:error, "the #{column} of a row of #{table} is not one of its values"}

      _ ->
        nil
    end)
  end
end
