defmodule Tejente.Knowledge.Imports.Domain.References do
  @moduledoc """
  What the rows of a package refer to among themselves and among the members (NI3). The database declares no
  foreign key, so an import asks here that every reference has what it names: a package with a dangling one is
  refused before anything is written.
  """

  # {collection, column, collection whose `id` it names}
  @references [
    {"knowledge.claim_states", "id", "knowledge.claims"},
    {"knowledge.disputes", "claim", "knowledge.claims"},
    {"knowledge.claim_fragments", "claim_id", "knowledge.claims"},
    {"knowledge.claim_fragments", "fragment_id", "knowledge.document_fragments"},
    {"knowledge.document_fragments", "document_id", "knowledge.documents"},
    {"knowledge.skill_versions", "skill_id", "knowledge.skills"},
    {"knowledge.pointer_revisions", "pointer_id", "knowledge.pointers"},
    {"knowledge.pointer_links", "pointer_id", "knowledge.pointers"},
    {"knowledge.entity_links", "entity_id", "knowledge.entities"},
    {"knowledge.entity_names", "entity_id", "knowledge.entities"},
    {"knowledge.work_notes", "work_id", "knowledge.work_items"},
    {"knowledge.work_dependencies", "work_id", "knowledge.work_items"},
    {"knowledge.work_dependencies", "depends_on", "knowledge.work_items"},
    {"knowledge.work_items", "case_id", "knowledge.cases"},
    {"knowledge.workflow_versions", "workflow_id", "knowledge.workflows"},
    {"knowledge.cases", "workflow_id", "knowledge.workflows"},
    {"knowledge.workflow_follows", "workflow_id", "knowledge.workflows"},
    {"knowledge.form_versions", "form_id", "knowledge.forms"},
    {"knowledge.form_submissions", "form_id", "knowledge.forms"},
    {"knowledge.form_submissions", "case_id", "knowledge.cases"},
    {"knowledge.disputes", "against", "knowledge.claims"}
  ]
  # `gaps.proposal` is not one: it names a claim or a pointer (`live_data`), and the claim a closed gap was
  # answered by may have been purged since with its entity

  # a column that names one of several collections, as another column says which
  @typed [
    {"knowledge.entity_links", "type", "target_id",
     %{"claim" => "knowledge.claims", "work" => "knowledge.work_items"}},
    {"knowledge.pointer_links", "from_type", "from_id",
     %{"claim" => "knowledge.claims", "entity" => "knowledge.entities"}}
  ]

  # what the links of a work name, inside its document
  @work_links %{
    "claim" => "knowledge.claims",
    "document" => "knowledge.documents",
    "work" => "knowledge.work_items"
  }

  # columns that name a member, or somebody who was one
  @members [
    {"knowledge.subscriptions", "recipient"},
    {"knowledge.workflow_follows", "recipient"},
    {"knowledge.onboarding_choices", "actor"},
    {"knowledge.handoffs", "sender"},
    {"knowledge.handoffs", "recipient"},
    {"knowledge.access_grants", "beneficiary"},
    {"knowledge.access_requests", "requester"}
  ]

  @targets (Enum.map(@references, &elem(&1, 2)) ++
              Enum.flat_map(@typed, &Map.values(elem(&1, 3))) ++ Map.values(@work_links))
           |> MapSet.new()

  @type t :: %{ids: map(), wanted: map()}

  @spec new() :: t()
  def new, do: %{ids: %{}, wanted: %{}}

  @doc "Notes what `line` of `collection` is and names; `:duplicate` for an id given twice."
  @spec add(t(), String.t(), map()) :: {:ok, t()} | {:error, String.t()}
  def add(acc, collection, line) do
    with {:ok, acc} <- define(acc, collection, line), do: {:ok, want(acc, collection, line)}
  end

  @doc "`:ok` when everything named is there; `actors` are the members and reserved actors."
  @spec check(t(), MapSet.t()) :: :ok | {:error, String.t()}
  def check(%{ids: ids, wanted: wanted}, actors) do
    Enum.find_value(wanted, :ok, fn
      {{collection, column, :member}, values} ->
        missing(collection, column, values, &member?(&1, actors))

      {{collection, column, target}, values} ->
        found = Map.get(ids, target, MapSet.new())
        missing(collection, column, values, &MapSet.member?(found, &1))
    end)
  end

  defp missing(collection, column, values, found?) do
    if value = Enum.find(values, &(not found?.(&1))),
      do: {:error, "#{collection}.#{column} names #{inspect(value)}, which the package has not"}
  end

  # a role, or a process of Tejente, is not a member
  defp member?("role:" <> _, _actors), do: true
  defp member?(actor, _actors) when actor in ["system", "instance-admin"], do: true
  defp member?("system:" <> _, _actors), do: true
  defp member?(actor, actors), do: MapSet.member?(actors, actor)

  defp define(acc, collection, %{"id" => id}) do
    # claim_states has one line per version of a claim, under the id of the claim
    if MapSet.member?(@targets, collection) do
      ids = Map.get(acc.ids, collection, MapSet.new())

      if MapSet.member?(ids, id),
        do: {:error, "#{collection} gives the id #{inspect(id)} twice"},
        else: {:ok, put_in(acc.ids[collection], MapSet.put(ids, id))}
    else
      {:ok, acc}
    end
  end

  defp define(acc, _collection, _line), do: {:ok, acc}

  defp want(acc, collection, line) do
    references =
      for {^collection, column, target} <- @references, do: {column, target}

    members = for {^collection, column} <- @members, do: {column, :member}

    named =
      for {column, target} <- references ++ members,
          do: {{collection, column, target}, line[column]}

    Enum.reduce(named ++ typed(collection, line) ++ linked(collection, line), acc, fn
      {_key, nil}, acc -> acc
      {key, value}, acc -> wanted(acc, key, value)
    end)
  end

  defp typed(collection, line) do
    for {^collection, type, column, targets} <- @typed,
        target = targets[line[type]],
        do: {{collection, column, target}, line[column]}
  end

  defp linked("knowledge.work_items" = collection, %{"data" => %{"f" => %{"links" => links}}})
       when is_list(links) do
    for %{"$am" => %{"type" => %{"$a" => type}, "id" => id}} <- links,
        target = @work_links[type],
        do: {{collection, "data.links", target}, id}
  end

  defp linked(_collection, _line), do: []

  defp wanted(acc, key, value) do
    update_in(
      acc.wanted,
      &Map.update(&1, key, MapSet.new([value]), fn set -> MapSet.put(set, value) end)
    )
  end
end
