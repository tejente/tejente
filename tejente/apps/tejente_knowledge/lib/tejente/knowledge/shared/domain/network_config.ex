defmodule Tejente.Knowledge.Shared.Domain.NetworkConfig do
  @moduledoc """
  The `network.json` of a network, validated (ID3): its area
  tree with effective policies and its actors. Pure; `parse/1` answers
  `{:ok, config}` or `{:error, problems}` with every problem found, so a seed
  is fixed in one go. A child area inherits its parent's effective policy and
  overrides what it states; `AreaTree` checks that it is never less
  restrictive.

  Keys are the JSON ones (`defaultVisibility`, `forbiddenData`…); the result
  uses the snake case of `WritePolicy`. `tokenSha256` is a legacy key: it is
  validated (two actors may not share one) and dropped, since identity comes
  from memberships (ADR-032).
  """
  alias Tejente.Knowledge.Shared.Domain.{
    Area,
    AreaTree,
    ForbiddenPatterns,
    IsoDuration,
    WritePolicy
  }

  # `expiry_warning`: the network's own notice before a claim expires (NS3), `nil` = the core's fixed one
  # `pointer_*_days`: the health of pointers (ADR-063), `nil` = the core's fixed ones
  # `role_cells`, `area_visibility`: what roles add to the areas and the visibility set by hand (ADR-065)
  # `closed_areas`: the areas closed by hand (`invisible` or `discoverable` of their own), where a grant above
  # does not reach (ADR-069); `grants`: per actor, the access grants in force (`%{id, area, level, until,
  # granted_by, request}`); `clock`: the clock of the network the end of a grant is compared with
  # `role_catalog`: the ids of the roles of the network's catalog that are not archived (ADR-080); set at the edge
  # `key_ceilings`: per actor, the most the key behind this request allows (ADR-065); set at the edge
  defstruct areas: [],
            role_cells: %{},
            area_visibility: %{},
            closed_areas: [],
            grants: %{},
            role_catalog: [],
            clock: nil,
            key_ceilings: %{},
            actors: %{},
            expiry_warning: nil,
            pointer_freshness_days: nil,
            pointer_unanswered_days: nil,
            pointer_suggestion_threshold: nil

  @type t :: %__MODULE__{
          areas: [Area.t()],
          actors: %{String.t() => map()},
          role_cells: %{{String.t(), String.t()} => atom()},
          area_visibility: %{String.t() => :invisible | :discoverable | :open},
          closed_areas: [String.t()],
          grants: %{String.t() => [map()]},
          role_catalog: [String.t()],
          clock: module() | nil,
          key_ceilings: %{String.t() => :read | :propose | :write | :decide | :owner},
          expiry_warning: String.t() | nil,
          pointer_freshness_days: pos_integer() | nil,
          pointer_unanswered_days: pos_integer() | nil,
          pointer_suggestion_threshold: number() | nil
        }

  @doc "The configuration with only the access grants still in force at `now` (AR5): the end needs no process."
  @spec current(t(), DateTime.t()) :: t()
  def current(%__MODULE__{grants: grants} = config, now) do
    current =
      Map.new(grants, fn {actor, list} ->
        {actor, Enum.filter(list, &(is_nil(&1.until) or DateTime.compare(&1.until, now) == :gt))}
      end)

    %{config | grants: current}
  end

  @role ~r/^role:[a-z0-9][a-z0-9-]*$/
  @slug ~r/^[a-z0-9][a-z0-9-]*$/
  @policy_keys ~w(level ttl requiredFields officialSource forbiddenData retention delegations defaultVisibility escalationDeadline custody)
  @area_keys ~w(id parent owner steward policy status retirementRejection description)
  @max_description 1000
  @actor_keys ~w(id kind roles tokenSha256 admin awaiting)
  @default %WritePolicy{level: :reviewed, default_visibility: "internal"}

  @spec parse(map()) :: {:ok, t()} | {:error, [String.t()]}
  def parse(input) when is_map(input) do
    areas = Map.get(input, "areas", [])
    actors = Map.get(input, "actors", [])
    defaults = Map.get(input, "defaults", %{})
    matrix = Map.get(input, "matrix", %{})

    problems =
      unknown_keys("config", input, ~w(areas actors defaults matrix)) ++
        matrix_problems(matrix) ++
        defaults_problems(defaults) ++
        area_problems(areas) ++ actor_problems(actors)

    if problems == [],
      do: with_matrix(build(areas, actors, defaults), matrix),
      else: {:error, problems}
  end

  def parse(_input), do: {:error, ["config must be an object"]}

  defp build(areas, actors, defaults) do
    declared = Map.new(areas, &{&1["id"], &1})
    root = %{@default | escalation_deadline: defaults["escalationDeadline"]}
    effective = Enum.map(areas, &area(&1, declared, root))

    case AreaTree.validate(effective) do
      [] ->
        {:ok,
         %__MODULE__{
           areas: effective,
           actors: Map.new(actors, &{&1["id"], actor(&1)}),
           expiry_warning: defaults["expiryWarning"],
           pointer_freshness_days: defaults["pointerFreshnessDays"],
           pointer_unanswered_days: defaults["pointerUnansweredDays"],
           pointer_suggestion_threshold: defaults["pointerSuggestionThreshold"]
         }}

      violations ->
        {:error, Enum.map(violations, &"area #{&1.area}: #{&1.message}")}
    end
  end

  # -- the matrix (ADR-065) ----------------------------------------------------

  @levels ~w(read propose write decide owner)
  @visibilities ~w(invisible discoverable open)

  defp matrix_problems(%{} = matrix) do
    unknown_keys("matrix", matrix, ~w(cells visibility closed)) ++
      check(
        Enum.all?(Map.get(matrix, "cells", []), &cell?/1),
        "matrix: each cell needs a role, an area and a level"
      ) ++
      check(
        Enum.all?(Map.get(matrix, "visibility", %{}), fn {_area, v} -> v in @visibilities end),
        "matrix: visibility must be invisible, discoverable or open"
      )
  end

  defp matrix_problems(_), do: ["matrix must be an object"]

  defp cell?(%{"role" => role, "area" => area, "level" => level}),
    do: role?(role) and is_binary(area) and level in @levels

  defp cell?(_), do: false

  defp with_matrix({:ok, config}, matrix) do
    cells =
      Map.new(Map.get(matrix, "cells", []), fn c ->
        {{c["role"], c["area"]}, String.to_atom(c["level"])}
      end)

    visibility =
      Map.new(Map.get(matrix, "visibility", %{}), fn {area, v} -> {area, String.to_atom(v)} end)

    closed = Map.get(matrix, "closed", [])

    {:ok, %{config | role_cells: cells, area_visibility: visibility, closed_areas: closed}}
  end

  defp with_matrix(error, _matrix), do: error

  # -- network defaults (NS3) ----------------------------------------------------

  # What the whole network fixes: the base of every area's policy and the notice before expiry. An area's own
  # value wins, a child inherits its parent's, and without any the core's fixed value applies.
  defp defaults_problems(%{} = defaults) do
    unknown_keys(
      "defaults",
      defaults,
      ~w(escalationDeadline expiryWarning pointerFreshnessDays pointerUnansweredDays pointerSuggestionThreshold)
    ) ++
      threshold_problems(defaults["pointerSuggestionThreshold"]) ++
      for(
        key <- ~w(pointerFreshnessDays pointerUnansweredDays),
        value = defaults[key],
        not (is_integer(value) and value > 0),
        do: "defaults: #{key} must be a positive number of days"
      ) ++
      for key <- ~w(escalationDeadline expiryWarning),
          value = defaults[key],
          not duration?(value) do
        "defaults: #{inspect(value)} must be an ISO 8601 duration such as P3D"
      end
  end

  defp defaults_problems(_), do: ["defaults must be an object"]

  defp threshold_problems(nil), do: []
  defp threshold_problems(value) when is_number(value) and value > 0 and value <= 1, do: []

  defp threshold_problems(_),
    do: ["defaults: pointerSuggestionThreshold must be a number above 0 and up to 1"]

  # -- areas ---------------------------------------------------------------------

  defp area_problems([]), do: ["areas must have at least one area"]

  defp area_problems(areas) when is_list(areas) do
    ids = Enum.map(areas, &(is_map(&1) && &1["id"]))

    Enum.flat_map(areas, &one_area/1) ++
      for id <- duplicates(ids), do: "area #{id} is defined twice"
  end

  defp area_problems(_), do: ["areas must be a list"]

  defp one_area(%{} = area) do
    label = "area #{inspect(area["id"])}"

    unknown_keys(label, area, @area_keys) ++
      check(Regex.match?(@slug, to_string(area["id"])), "#{label}: id must be a lowercase slug") ++
      check(role?(area["owner"]), "#{label}: owner must look like \"role:site-manager\"") ++
      check(is_nil(area["steward"]) or role?(area["steward"]), "#{label}: steward must be a role") ++
      check(
        description?(area["description"]),
        "#{label}: description must be a text of at most #{@max_description} characters"
      ) ++
      check(
        area["status"] in [nil, "active", "retiring"],
        "#{label}: status must be active or retiring"
      ) ++
      policy_problems(label, Map.get(area, "policy", %{}))
  end

  defp one_area(_), do: ["areas must be objects"]

  defp policy_problems(label, %{} = policy) do
    unknown_keys("#{label} policy", policy, @policy_keys) ++
      level_problems(label, policy) ++
      duration_problems(label, policy) ++
      Enum.flat_map(policy["forbiddenData"] || [], &forbidden_problem(label, &1)) ++
      visibility_problems(label, policy["defaultVisibility"]) ++
      custody_problems(label, policy["custody"])
  end

  defp policy_problems(label, _), do: ["#{label}: policy must be an object"]

  @max_custody_bytes 100 * 1024 * 1024

  defp custody_problems(_label, nil), do: []

  defp custody_problems(label, %{} = custody) do
    types = custody["fileTypes"]
    max = custody["maxBytes"]

    unknown_keys("#{label} custody", custody, ~w(fileTypes maxBytes)) ++
      check(
        is_nil(types) or (is_list(types) and Enum.all?(types, &is_binary/1)),
        "#{label}: custody fileTypes must be a list of extensions or media types"
      ) ++
      check(
        is_nil(max) or (is_integer(max) and max in 1..@max_custody_bytes),
        "#{label}: custody maxBytes must be between 1 and #{@max_custody_bytes}"
      )
  end

  defp custody_problems(label, _), do: ["#{label}: custody must be an object"]

  defp level_problems(label, policy) do
    level = policy["level"]

    check(
      is_nil(level) or level in ~w(open reviewed protected),
      "#{label}: level must be open, reviewed or protected"
    )
  end

  defp duration_problems(label, policy) do
    ttls =
      case policy["ttl"] do
        %{} = by_tag -> Map.values(by_tag)
        nil -> []
        ttl -> [ttl]
      end

    for d <- ttls ++ List.wrap(policy["escalationDeadline"]), not duration?(d) do
      "#{label}: #{inspect(d)} must be an ISO 8601 duration such as P6M"
    end
  end

  defp forbidden_problem(label, rule) do
    case ForbiddenPatterns.pattern_for(rule) do
      {:ok, _} -> []
      {:error, message} -> ["#{label}: #{message}"]
    end
  end

  defp visibility_problems(_label, nil), do: []

  defp visibility_problems(label, v),
    do:
      check(
        v in ["public", "internal"] or role?(v),
        "#{label}: defaultVisibility must be public, internal or a role"
      )

  defp area(declared_area, declared, root) do
    policy = effective(declared_area["id"], declared, MapSet.new(), root)

    %Area{
      id: declared_area["id"],
      parent: declared_area["parent"],
      owner: declared_area["owner"],
      steward: declared_area["steward"],
      description: declared_area["description"],
      policy: policy,
      status: if(declared_area["status"] == "retiring", do: :retiring, else: :active)
    }
  end

  defp effective(id, declared, seen, root) do
    with %{} = area <- declared[id], false <- MapSet.member?(seen, id) do
      parent =
        if area["parent"],
          do: effective(area["parent"], declared, MapSet.put(seen, id), root),
          else: root

      apply_policy(parent, Map.get(area, "policy", %{}))
    else
      _ -> root
    end
  end

  @fields %{
    "level" => {:level, &__MODULE__.level/1},
    "ttl" => {:ttl, &Function.identity/1},
    "requiredFields" => {:required_fields, &Function.identity/1},
    "officialSource" => {:official_source, &Function.identity/1},
    "forbiddenData" => {:forbidden_data, &Function.identity/1},
    "retention" => {:retention, &__MODULE__.retention/1},
    "delegations" => {:delegations, &__MODULE__.delegations/1},
    "defaultVisibility" => {:default_visibility, &Function.identity/1},
    "escalationDeadline" => {:escalation_deadline, &Function.identity/1},
    "custody" => {:custody, &__MODULE__.custody/1}
  }

  defp apply_policy(base, own) do
    Enum.reduce(own, base, fn {key, value}, acc ->
      case Map.fetch(@fields, key) do
        {:ok, {field, convert}} -> Map.put(acc, field, convert.(value))
        :error -> acc
      end
    end)
  end

  @doc false
  def level(level), do: String.to_existing_atom(level)

  @doc false
  def retention(rules),
    do:
      for(
        r <- rules,
        do: %{file_type: r["fileType"], keep: r["keep"], visibility: r["visibility"]}
      )

  @doc false
  def custody(rules),
    do:
      %{file_types: rules["fileTypes"], max_bytes: rules["maxBytes"]}
      |> Map.reject(fn {_k, v} -> is_nil(v) end)

  @doc false
  def delegations(rules) do
    for r <- rules do
      base = %{to: r["to"], actions: r["actions"]}
      if r["until"], do: Map.put(base, :until, until(r["until"])), else: base
    end
  end

  defp until(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _} -> at
      _ -> nil
    end
  end

  # -- actors --------------------------------------------------------------------

  defp actor_problems(actors) when is_list(actors) do
    ids = Enum.map(actors, &(is_map(&1) && &1["id"]))
    tokens = for %{"tokenSha256" => t} <- actors, do: t

    Enum.flat_map(actors, &one_actor/1) ++
      for(id <- duplicates(ids), do: "actor #{id} is defined twice") ++
      check(duplicates(tokens) == [], "two actors have the same token")
  end

  defp actor_problems(_), do: ["actors must be a list"]

  defp one_actor(%{} = actor) do
    id = actor["id"]

    unknown_keys("actors", actor, @actor_keys) ++
      check(
        is_binary(id) and not Regex.match?(~r/^(role:|system:)|\s/, id),
        "actors: id #{inspect(id)} must not start with role: or system: nor contain spaces"
      ) ++
      check(
        actor["kind"] in ["person", "agent"],
        "actors: #{inspect(id)} kind must be person or agent"
      ) ++
      check(
        Enum.all?(actor["roles"] || [], &role?/1),
        "actors: #{inspect(id)} roles must look like \"role:site-manager\""
      ) ++
      check(
        is_nil(actor["tokenSha256"]) or
          Regex.match?(~r/^[0-9a-f]{64}$/, to_string(actor["tokenSha256"])),
        "actors: #{inspect(id)} tokenSha256 must be 64 hex digits"
      )
  end

  defp one_actor(_), do: ["actors must be objects"]

  defp actor(a) do
    actor = %{id: a["id"], kind: String.to_existing_atom(a["kind"]), roles: a["roles"] || []}
    actor = if a["admin"] == true, do: Map.put(actor, :admin, true), else: actor
    # of an imported network, not yet joined (ADR-158): nothing is sent to them
    if a["awaiting"] == true, do: Map.put(actor, :awaiting, true), else: actor
  end

  # -- helpers -------------------------------------------------------------------

  defp unknown_keys(label, map, allowed) do
    for key <- Map.keys(map), key not in allowed, do: "#{label}: unknown field #{key}"
  end

  defp check(true, _message), do: []
  defp check(false, message), do: [message]

  defp description?(nil), do: true

  defp description?(value),
    do: is_binary(value) and String.length(value) <= @max_description

  defp role?(value), do: is_binary(value) and Regex.match?(@role, value)

  defp duration?(value), do: is_binary(value) and match?({:ok, _}, IsoDuration.new(value))

  defp duplicates(values),
    do:
      values
      |> Enum.frequencies()
      |> Enum.filter(fn {_, n} -> n > 1 end)
      |> Enum.map(&elem(&1, 0))
end
