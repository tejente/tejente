defmodule Tejente.Networks.Networks.Application.ImportCheck do
  @moduledoc """
  The rules the rows of `networks` of a package must keep (NI3, NI4): what the screens and the API would refuse is
  refused here too. No role gives anything outside the network, and no name may be taken for a process of
  Tejente or for the instance.
  """
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Domain.Matrix

  @actor ~r/\A[a-z0-9][a-z0-9:_-]{0,199}\z/
  @role ~r/\Arole:[a-z0-9][a-z0-9-]{0,99}\z/
  @email ~r/\A[^@\s<>"']+@[^@\s<>"']+\.[^@\s<>"']+\z/

  @spec run(%{String.t() => [map()]}, module()) :: :ok | {:error, String.t()}
  def run(collections, area_validator) do
    rows = &Map.get(collections, "networks." <> &1, [])

    with :ok <- one(rows.("networks")),
         :ok <- at_most_one(rows.("settings")),
         :ok <- areas(rows.("settings"), area_validator),
         :ok <- all(rows.("memberships"), &member/1, "a member is not right"),
         :ok <- unique(rows.("memberships"), "actor_id"),
         :ok <- unique(rows.("memberships"), "name"),
         :ok <- unique(rows.("memberships"), "email"),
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

  # "system", "system:…" and "instance-admin" are how Tejente and the instance sign what they do
  defp actor?(id),
    do:
      is_binary(id) and Regex.match?(@actor, id) and id not in ["system", "instance-admin"] and
        not String.starts_with?(id, ["system:", "role:"])

  defp role?(id), do: is_binary(id) and Regex.match?(@role, id)

  defp name?(name), do: match?({:ok, ^name}, Membership.name(name))

  defp email?(nil), do: true
  defp email?(email), do: is_binary(email) and Regex.match?(@email, email)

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
