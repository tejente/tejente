defmodule TejenteWeb.RoleErrors do
  @moduledoc """
  The refusals of the role catalog (RO1-RO3) as a sentence for the screens, as the active language writes it (domain `errors`). `describe/1` returns
  `nil` for an error that is not about roles, so each screen keeps its own words for the rest.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Networks.Roles.Domain.Role

  @spec describe(term()) :: String.t() | nil
  def describe({:role_not_in_catalog, roles}),
    do:
      dgettext(
        "errors",
        "%{roles} is not in the role catalog. Create it first in Administer · Roles.",
        roles: Enum.join(roles, ", ")
      )

  def describe({:role_archived, roles}),
    do:
      dgettext("errors", "%{roles} is archived: it cannot be given or changed.",
        roles: Enum.join(roles, ", ")
      )

  def describe({:role_in_use, %{members: members, areas: areas, invitations: invitations}}),
    do:
      dgettext("errors", "It cannot be deleted: it is still in use.") <>
        " " <>
        phrase(members, &dgettext("errors", "Held by %{names}.", names: &1)) <>
        phrase(areas, &dgettext("errors", "The areas that answer to it: %{names}.", names: &1)) <>
        phrase(
          invitations,
          &dgettext("errors", "It is in open invitations of %{names}.", names: &1)
        ) <> dgettext("errors", "Remove it first.")

  def describe({:already_exists, Role, _id}),
    do: dgettext("errors", "There is already a role with that name.")

  def describe({:invalid, Role, :name}),
    do:
      dgettext(
        "errors",
        "The name needs between 1 and 60 characters and some letter or number: the identifier comes from it."
      )

  def describe({:invalid, Role, :description}),
    do: dgettext("errors", "The description allows at most 500 characters.")

  def describe({:not_found, Role, _id}),
    do: dgettext("errors", "That role is not in the catalog.")

  def describe(:admin_role_protected),
    do: dgettext("errors", "The admin role can never be archived.")

  def describe({:last_admin, _}),
    do:
      dgettext(
        "errors",
        "The network cannot be left without administrators: appoint someone else first."
      )

  def describe({:invalid, Tejente.Networks.Memberships.Domain.Membership, :reason}),
    do:
      dgettext(
        "errors",
        "To grant role:admin a reason is needed: use role assign."
      )

  def describe(_other), do: nil

  defp phrase([], _sentence), do: ""
  defp phrase(names, sentence), do: sentence.(Enum.join(names, ", ")) <> " "
end
