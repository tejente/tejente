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

  # What a field holds where its default does not say it: `:map`, `:text`, `:boolean`, a closed list of atoms, or
  # `{:list, element}` with element `:map`, `:text`, `:atom` or `{:struct, module}`. A default that is a
  # boolean, an integer, a map or a list says it; a list has its elements declared here.
  @kinds %{
    {AccessRequest, :history} => {:list, :map},
    {AccessRequest, :level} => {:one_of, [:read, :propose]},
    {AccessRequest, :state} => {:one_of, [:pending, :approved, :rejected, :cancelled, :expired]},
    {AccessGrant, :level} => {:one_of, [:read, :propose]},
    {AccessGrant, :state} => {:one_of, [:active, :revoked, :expired]},
    {Case, :history} => {:list, :map},
    {Case, :attachments} => {:list, :map},
    {Case, :steps} => {:list, :map},
    {Claim, :context} => {:list, :text},
    {Claim, :suspicion_causes} => {:list, {:struct, SuspicionCause}},
    {Claim, :tags} => {:list, :text},
    {Claim, :pending_links} => {:list, :map},
    {Claim, :source} => :map,
    {Dispute, :reasons} => {:list, :text},
    {Dispute, :reporters} => {:list, :text},
    {Document, :versions} => {:list, :map},
    {Document, :downloads} => {:list, :map},
    {Document, :share_with} => {:list, :map},
    {Document, :tags} => {:list, :text},
    {Entity, :aliases} => {:list, :text},
    {Entity, :history} => {:list, :map},
    {Follow, :events} => {:list, :map},
    {Form, :state} => {:one_of, [:draft, :published, :paused, :archived]},
    {Form, :visibility} => {:one_of, [:inherit, :listed, :hidden]},
    {FormVersion, :fields} => {:list, {:struct, Field}},
    {FormVersion, :state} => {:one_of, [:draft, :published]},
    {Field, :options} => {:list, :text},
    {Gap, :requesters} => {:list, :text},
    {Gap, :roles} => {:list, :text},
    {Handoff, :messages} => {:list, :map},
    {Handoff, :acks} => {:list, :map},
    {ImportJob, :context} => {:list, :text},
    {ImportJob, :counts} => :map,
    {ImportJob, :status} => {:one_of, [:pending, :running, :done, :failed]},
    {ImportJob, :mode} => {:one_of, [:once, :pre_extracted]},
    {ImportJob, :official} => :boolean,
    {ImportJob, :links} => {:list, :map},
    {ImportJob, :pre_extracted} => {:list, :map},
    {Pointer, :history} => {:list, :map},
    {Pointer, :state} => {:one_of, [:proposed, :active, :retired, :rejected]},
    {PointerRevision, :state} => {:one_of, [:pending, :approved, :rejected]},
    {PointerRevision, :params} => :map,
    {Skill, :history} => {:list, :map},
    {Skill, :level} => {:one_of, [:optional, :recommended, :required]},
    {Skill, :kind} => {:one_of, [:area, :system]},
    {SkillVersion, :history} => {:list, :map},
    {Subscription, :events} => {:list, :atom},
    {Subscription, :target} => :map,
    {Work, :assignees} => {:list, :map},
    {Work, :links} => {:list, :map},
    {Work, :history} => {:list, :map},
    {Work, :claim} => :map,
    {Workflow, :state} => {:one_of, [:proposed, :active, :rejected, :archived]},
    {WorkflowVersion, :phases} => {:list, {:struct, Phase}},
    {WorkflowVersion, :notifies} => {:list, :map},
    {WorkflowVersion, :state} => {:one_of, [:pending, :approved, :rejected]},
    {Phase, :branches} => {:list, :map}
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

  @doc """
  A line of `table` that passed `check/4`, with every yes or no nobody answered written as no, in the struct of a
  document and in those it holds: code asks them with `and` and `not`, which take no `nil`.
  """
  @spec answered(String.t(), map()) :: map()
  def answered(table, line) do
    Enum.reduce(columns(table), line, fn column, line ->
      if is_nil(line[column]) or {table, column} in @plain,
        do: line,
        else: Map.update!(line, column, &answered_document/1)
    end)
  end

  defp answered_document(value) do
    term = Codec.decode(value)

    case with_answers(term) do
      ^term -> value
      answered -> Codec.encode(answered)
    end
  end

  # only the structs of Tejente have a yes or no; another (a date, a set) is left as it is
  defp with_answers(%module{} = term) do
    if module in @inner or Enum.any?(@documents, &match?({_, ^module}, &1)),
      do: struct!(module, Map.new(Map.from_struct(term), &answer(module, &1))),
      else: term
  end

  defp with_answers(%{} = map), do: Map.new(map, fn {k, v} -> {k, with_answers(v)} end)
  defp with_answers(list) when is_list(list), do: Enum.map(list, &with_answers/1)
  defp with_answers(term), do: term

  # a yes or no that starts as `nil` (`ImportJob.official`) is one its writer may leave unanswered
  defp answer(module, {field, nil}),
    do: {field, if(is_boolean(Map.fetch!(module.__struct__(), field)), do: false)}

  defp answer(_module, {field, value}), do: {field, with_answers(value)}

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

  @doc "`:ok`, or which field of a struct, or of one inside it, is of another kind."
  @spec fields(struct()) :: :ok | {:error, String.t()}
  def fields(%module{} = term) do
    defaults = module.__struct__()

    Enum.find_value(Map.from_struct(term), :ok, fn {field, value} ->
      kind = Map.get(@kinds, {module, field}) || kind(Map.fetch!(defaults, field))

      cond do
        field in @texts and not (is_nil(value) or is_binary(value)) -> wrong(field)
        String.ends_with?(Atom.to_string(field), "_at") and not time?(value) -> wrong(field)
        true -> of_kind(field, kind, Map.fetch!(defaults, field), value)
      end
    end)
  end

  defp kind(default) when is_boolean(default), do: :boolean
  defp kind(default) when is_integer(default), do: :integer
  defp kind(default) when is_list(default), do: {:list, :undeclared}
  defp kind(%{} = default) when not is_struct(default), do: :map
  defp kind(_default), do: :any

  # a field that starts empty may be empty; one that starts with a value keeps having one, but for a yes or no,
  # where nothing reads as no
  defp of_kind(_field, :boolean, _default, nil), do: nil
  defp of_kind(field, _kind, default, nil), do: unless(is_nil(default), do: wrong(field))

  defp of_kind(field, {:list, element}, _default, values) do
    if is_list(values),
      do: Enum.find_value(values, &element(field, element, &1)),
      else: wrong(field)
  end

  defp of_kind(field, kind, _default, value) do
    unless fits?(kind, value), do: wrong(field)
  end

  defp fits?(:any, value), do: inner(value) == :ok
  defp fits?(:boolean, value), do: is_boolean(value)
  defp fits?(:integer, value), do: is_integer(value)
  defp fits?(:text, value), do: is_binary(value)
  defp fits?(:atom, value), do: is_atom(value)
  defp fits?(:map, value), do: is_map(value) and not is_struct(value)
  defp fits?({:one_of, allowed}, value), do: value in allowed

  # an element of a list whose kind nobody declared is whatever the document may hold
  defp element(field, :undeclared, value), do: element(field, :any, value)

  defp element(field, {:struct, module}, %module{} = value) do
    case fields(value) do
      :ok -> nil
      _ -> wrong(field)
    end
  end

  defp element(field, {:struct, _module}, _value), do: wrong(field)
  defp element(field, kind, value), do: unless(fits?(kind, value), do: wrong(field))

  defp inner(%module{} = value) when module in @inner, do: fields(value)
  defp inner(_value), do: :ok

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
