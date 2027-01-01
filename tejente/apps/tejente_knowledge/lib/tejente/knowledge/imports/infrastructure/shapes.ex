defmodule Tejente.Knowledge.Imports.Infrastructure.Shapes do
  @moduledoc """
  What each stored document of `knowledge` may be (NI4): the closed list, per column, of the struct it decodes
  to and of the structs it may hold, and of the fields whose values are closed. A new column written with
  `Codec` is declared here, or an import of it is refused.
  """
  alias Tejente.Knowledge.AccessRequests.Domain.{AccessGrant, AccessRequest}
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Disputes.Domain.Dispute
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityTombstone, EntityType}
  alias Tejente.Knowledge.Follows.Domain.Follow
  alias Tejente.Knowledge.Forms.Domain.{Field, Form, FormVersion, Submission}
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Imports.Infrastructure.SafeTerm
  alias Tejente.Knowledge.Ingest.Domain.ImportJob
  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRevision}
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Shared.Infrastructure.Codec
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}
  alias Tejente.Knowledge.Subscriptions.Domain.Subscription
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Domain.{Phase, Workflow, WorkflowVersion}

  # structs kept inside others
  @inner [SuspicionCause, Phase, Field]

  # {table, column} => the struct it is, or :map
  @documents %{
    {"knowledge.events", "data"} => :map,
    {"knowledge.claims", "data"} => Claim,
    {"knowledge.claim_states", "snapshot"} => Claim,
    {"knowledge.gaps", "data"} => Gap,
    {"knowledge.disputes", "data"} => Dispute,
    {"knowledge.subscriptions", "data"} => Subscription,
    {"knowledge.guide_examples", "data"} => :map,
    {"knowledge.documents", "data"} => Document,
    {"knowledge.import_jobs", "data"} => ImportJob,
    {"knowledge.skills", "data"} => Skill,
    {"knowledge.skill_versions", "data"} => SkillVersion,
    {"knowledge.pointers", "data"} => Pointer,
    {"knowledge.pointers", "health_episode"} => :map,
    {"knowledge.pointer_revisions", "data"} => PointerRevision,
    {"knowledge.entities", "data"} => Entity,
    {"knowledge.entity_types", "data"} => EntityType,
    {"knowledge.entity_tombstones", "data"} => EntityTombstone,
    {"knowledge.handoffs", "data"} => Handoff,
    {"knowledge.work_items", "data"} => Work,
    {"knowledge.access_requests", "data"} => AccessRequest,
    {"knowledge.access_grants", "data"} => AccessGrant,
    {"knowledge.workflows", "data"} => Workflow,
    {"knowledge.workflow_versions", "data"} => WorkflowVersion,
    {"knowledge.workflow_versions", "notifies"} => :term,
    {"knowledge.workflow_versions", "systems"} => :term,
    {"knowledge.cases", "data"} => Case,
    {"knowledge.workflow_follows", "data"} => Follow,
    {"knowledge.forms", "data"} => Form,
    {"knowledge.form_versions", "data"} => FormVersion,
    {"knowledge.form_submissions", "data"} => Submission
  }

  # columns that are plain JSON of what somebody wrote, read as it is and never decoded
  @plain [{"knowledge.form_submissions", "content"}]

  @doc "The columns of `table` that hold a stored document or plain JSON."
  @spec columns(String.t()) :: [String.t()]
  def columns(table) do
    for({{^table, column}, _} <- @documents, do: column) ++
      for {^table, column} <- @plain, do: column
  end

  @doc "`:ok`, or why the value of `column` of a line of `table` is refused."
  @spec check(String.t(), String.t(), term(), map()) :: :ok | {:error, String.t()}
  def check(table, column, value, line) do
    cond do
      is_nil(value) -> :ok
      {table, column} in @plain -> plain(value)
      true -> document(Map.fetch!(@documents, {table, column}), value, line)
    end
  end

  defp plain(%{} = _value), do: :ok
  defp plain(_value), do: {:error, "is not an object"}

  defp document(shape, value, line) do
    structs = structs(shape)

    with :ok <- SafeTerm.check(value, structs),
         :ok <- top(shape, value) do
      decoded(shape, value, line)
    end
  end

  defp structs(:map), do: closed(all())
  defp structs(:term), do: closed(@inner)
  defp structs(module), do: closed([module | @inner])

  defp all, do: Enum.uniq(for({_, m} <- @documents, is_atom(m), m not in [:map, :term], do: m))

  defp closed(modules), do: Map.new(modules ++ @inner, &{&1, values(&1)})

  # the fields of a struct with a closed set of values
  defp values(Claim), do: %{state: Claim.states(), type: Claim.types()}
  defp values(Work), do: %{state: Work.states(), priority: Work.priorities()}
  defp values(Case), do: %{state: Case.states()}
  defp values(Dispute), do: %{type: [:contradiction, :doubtful, :duplicate]}
  defp values(Gap), do: %{state: [:predicted, :open, :proposed, :resolved, :closed]}
  defp values(Document), do: %{status: [:active, :retired]}
  defp values(SkillVersion), do: %{state: SkillVersion.states(), channel: SkillVersion.channels()}
  defp values(_), do: %{}

  defp top(:term, _value), do: :ok
  defp top(:map, %{"$am" => _}), do: :ok
  defp top(:map, %{"$m" => _}), do: :ok

  defp top(module, %{"$s" => name}) do
    if name == Atom.to_string(module), do: :ok, else: not_one(module)
  end

  defp top(module, _value), do: not_one(module)

  defp not_one(module), do: {:error, "is not a #{inspect(module)}"}

  # it decodes to what it says, agrees with the columns beside it and its fields are of their kind
  defp decoded(:term, value, _line), do: tap_decode(value, fn _ -> :ok end)
  defp decoded(:map, value, _line), do: tap_decode(value, fn term -> map(term) end)

  defp decoded(module, value, line) do
    tap_decode(value, fn
      %^module{} = term -> with :ok <- fields(term), do: agrees(term, line)
      _ -> not_one(module)
    end)
  end

  defp tap_decode(value, then_check) do
    value |> Codec.decode() |> then_check.()
  rescue
    _ -> {:error, "cannot be read"}
  end

  defp map(%{} = term), do: if(is_struct(term), do: {:error, "is not a map"}, else: :ok)
  defp map(_term), do: {:error, "is not a map"}

  @texts [:id, :area, :name, :text, :title, :description, :author, :owner, :recipient, :question]

  defp fields(%module{} = term) do
    defaults = module.__struct__()

    Enum.find_value(Map.from_struct(term), :ok, fn {field, value} ->
      default = Map.fetch!(defaults, field)

      cond do
        field in @texts and not (is_nil(value) or is_binary(value)) -> wrong(field)
        String.ends_with?(Atom.to_string(field), "_at") and not time?(value) -> wrong(field)
        is_list(default) and not is_list(value) -> wrong(field)
        true -> nil
      end
    end)
  end

  defp wrong(field), do: {:error, "has a #{field} of another kind"}

  defp time?(nil), do: true
  defp time?(%DateTime{}), do: true
  defp time?(%Date{}), do: true
  defp time?(_), do: false

  # the columns repeat what the document says: code reads one or the other
  defp agrees(term, line) do
    Enum.find_value(["id", "area", "state"], :ok, fn column ->
      field = String.to_existing_atom(column)

      with {:ok, stored} when not is_nil(stored) <- Map.fetch(term, field),
           {:ok, beside} <- Map.fetch(line, column),
           false <- beside == to_string(stored) do
        {:error, "says another #{column} than its row"}
      else
        _ -> nil
      end
    end)
  end
end
