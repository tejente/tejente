defmodule Tejente.Networks.Networks.Application.ImportCheck do
  @moduledoc """
  The rules the rows of `networks` of a package must keep (NI3, NI4): what the screens and the API would refuse is
  refused here too. No role gives anything outside the network, and no name may be taken for a process of
  Tejente or for the instance.
  """
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Domain.{Network, NetworkImport}
  alias Tejente.Networks.Roles.Domain.{Matrix, Templates}
  alias Tejente.Networks.Settings.Domain.NetworkDefaults
  alias Tejente.Networks.Shared.Domain.Identity

  @doc "`{table, column} => values` of the text columns that take a closed list; nil is always taken."
  def closed do
    %{
      {"roles", "state"} => ["active", "archived"],
      {"roles", "template"} => Enum.map(Templates.names(), &to_string/1),
      {"roles", "area_scope"} => ["all", "internal"],
      {"roles", "area_level"} => Matrix.levels(),
      {"role_area_levels", "level"} => Matrix.levels(),
      {"area_visibility", "visibility"} => Matrix.visibilities(),
      {"memberships", "kind"} => ["person", "agent"],
      {"settings", "default_ttl"} => NetworkDefaults.ttl_options(),
      {"settings", "default_level"} => NetworkDefaults.level_options(),
      {"settings", "escalation_deadline"} => NetworkDefaults.escalation_options(),
      {"settings", "expiry_warning"} => NetworkDefaults.warning_options()
    }
    |> Map.new(fn {{table, column}, values} -> {{"networks." <> table, column}, values} end)
  end

  # ids, names and prose, and the columns the rules below check by their form; also what only a history says was
  # done, which nothing acts on and an older or newer release may word otherwise
  @elsewhere %{
    "admin_log" => ~w(by on reason source_id event),
    "area_visibility" => ~w(area_id),
    "memberships" => ~w(actor_id name roles),
    "networks" => ~w(id name),
    "reserved_actors" => ~w(actor_id),
    "role_area_levels" => ~w(role_id area_id),
    "role_assignment_history" => ~w(actor_id role_id by reason request_id action),
    "role_history" => ~w(role_id actor_id reason request_id action),
    "roles" => ~w(id name description),
    "settings" => ~w(retired_area_ids description)
  }

  @doc "The text columns that take any text, or whose form is checked."
  def elsewhere do
    for {table, columns} <- @elsewhere, column <- columns, into: MapSet.new() do
      {"networks." <> table, column}
    end
  end

  @spec run(%{String.t() => [map()]}, module()) :: :ok | {:error, String.t()}
  def run(collections, area_validator) do
    rows = &Map.get(collections, "networks." <> &1, [])

    with :ok <- values(collections),
         :ok <- one(rows.("networks")),
         :ok <- all(rows.("networks"), &named?/1, "the network has no name"),
         :ok <- at_most_one(rows.("settings")),
         :ok <- areas(rows.("settings"), area_validator),
         :ok <- all(rows.("memberships"), &member/1, "a member is not right"),
         :ok <- one_each(NetworkImport.settle(rows.("memberships"))),
         :ok <- all(rows.("admin_log"), &is_map(&1["detail"]), "a detail of the log is not one"),
         :ok <- all(rows.("role_history"), &changes?/1, "a change of a role is not one"),
         :ok <- all(rows.("reserved_actors"), &actor?(&1["actor_id"]), "a reserved actor is not"),
         :ok <- all(rows.("roles"), &role?(&1["id"]), "a role has an id that is not one"),
         :ok <-
           all(rows.("role_area_levels"), &level?(&1, rows.("roles")), "a level is not right"),
         do:
           all(
             rows.("area_visibility"),
             &(&1["visibility"] in Matrix.visibilities()),
             "a visibility is not right"
           )
  end

  defp values(collections) do
    Enum.find_value(closed(), :ok, fn {{table, column}, allowed} ->
      unless Enum.all?(
               Map.get(collections, table, []),
               &(is_nil(&1[column]) or &1[column] in allowed)
             ),
             do: {:error, "the #{column} of a row of #{table} is not one of its values"}
    end)
  end

  defp named?(line), do: match?({:ok, _}, Network.name(line["name"]))

  defp one_each(members) do
    with :ok <- unique(members, "actor_id"),
         :ok <- unique(members, "name"),
         do: unique(members, "email")
  end

  # what their readers take them for: an object, or nothing
  defp changes?(line), do: is_nil(line["changes"]) or is_map(line["changes"])

  defp one([_]), do: :ok
  defp one(_), do: {:error, "the package has not one network"}

  defp at_most_one(rows) when length(rows) <= 1, do: :ok
  defp at_most_one(_), do: {:error, "the package has settings twice"}

  defp areas([], _validator), do: :ok

  defp areas([%{"areas" => areas}], validator) when is_list(areas) do
    if Enum.all?(areas, &is_map/1) and validator.validate(areas) == :ok,
      do: :ok,
      else: {:error, "the areas of the settings are not a configuration Tejente takes"}
  rescue
    _ -> {:error, "the areas of the settings are not a configuration Tejente takes"}
  end

  defp areas(_, _), do: {:error, "the areas of the settings are not a list"}

  defp all(rows, valid?, why) do
    if Enum.all?(rows, valid?), do: :ok, else: {:error, why}
  end

  defp member(m) do
    actor?(m["actor_id"]) and m["kind"] in ["person", "agent"] and is_boolean(m["admin"]) and
      is_list(m["roles"]) and Enum.all?(m["roles"], &role?/1) and name?(m["name"]) and
      email?(m["email"]) and until?(m["role_until"]) and reasons?(m["role_reason"])
  end

  # "system", "system:…" and "instance-admin" are how Tejente and the instance sign what they do: a package
  # somebody else wrote brings none (NI4)
  defp actor?(id),
    do:
      Identity.actor_id?(id) and id not in ["system", "instance-admin"] and
        not String.starts_with?(id, "system:")

  defp role?(id), do: Identity.role_id?(id)

  defp name?(name), do: match?({:ok, ^name}, Membership.name(name))

  defp email?(nil), do: true
  defp email?(email), do: Identity.email?(email)

  defp until?(nil), do: true

  defp until?(%{} = map),
    do:
      Enum.all?(map, fn {role, at} ->
        role?(role) and is_binary(at) and match?({:ok, _, _}, DateTime.from_iso8601(at))
      end)

  defp until?(_), do: false

  defp reasons?(nil), do: true

  defp reasons?(%{} = map),
    do: Enum.all?(map, fn {role, why} -> role?(role) and (is_nil(why) or is_binary(why)) end)

  defp reasons?(_), do: false

  defp level?(line, roles),
    do: line["level"] in Matrix.levels() and Enum.any?(roles, &(&1["id"] == line["role_id"]))

  defp unique(rows, field) do
    values = for row <- rows, is_binary(row[field]), do: String.downcase(row[field])

    if Enum.uniq(values) == values,
      do: :ok,
      else: {:error, "two members have the same #{field}"}
  end
end
