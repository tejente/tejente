defmodule TejenteWeb.MemberErrors do
  @moduledoc """
  The refusals of the member use cases (MB1-MB5, IV1, RO3, AH3) as a sentence for the admin screens, as the
  active language writes it (domain `errors`). The Miembros tab and the member page share them.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.RoleErrors

  @spec describe(term(), map()) :: String.t()
  def describe({:forbidden, _}, _),
    do: dgettext("errors", "You are not allowed to administer this network.")

  def describe({:role_not_in_catalog, _} = error, _), do: RoleErrors.describe(error)

  def describe(:actor_taken, %{actor_id: id}),
    do:
      dgettext("errors", "“%{id}” is already in use in this network. Choose another name.",
        id: id
      )

  def describe(:actor_reserved, %{actor_id: id}),
    do:
      dgettext(
        "errors",
        "“%{id}” belonged to someone who left the network and cannot be reused.",
        id: id
      )

  def describe({:awaiting_member, actor_id}, _),
    do:
      dgettext(
        "errors",
        "That e-mail belongs to “%{id}”, a member of this network who has not joined yet. They keep that name, and cannot be invited under another one.",
        id: actor_id
      )

  def describe({:invalid, _, :email}, _), do: dgettext("errors", "The e-mail is not valid.")

  def describe({:invalid, _, :actor_id}, _),
    do:
      dgettext(
        "errors",
        "The name in the network only allows lowercase letters, numbers, hyphens and colons."
      )

  def describe({:invalid, _, :roles}, _),
    do: dgettext("errors", "Roles must look like “role:site-manager”.")

  def describe({:invalid, _, :kind}, _),
    do: dgettext("errors", "The kind must be person or agent.")

  def describe(:last_admin, _),
    do:
      dgettext(
        "errors",
        "The network cannot be left without administrators: appoint someone else first."
      )

  def describe({:last_admin, _}, ctx), do: describe(:last_admin, ctx)

  def describe(:admin_role_protected, _),
    do: dgettext("errors", "The admin role can never be archived.")

  def describe({:invalid, Tejente.Networks.Memberships.Domain.Membership, :reason}, _),
    do:
      dgettext(
        "errors",
        "To grant role:admin a reason is needed: use role assign."
      )

  def describe(:name_taken, _), do: dgettext("errors", "Another member already has that name.")

  def describe({:invalid, _, :name}, _),
    do:
      dgettext(
        "errors",
        "The name has at most 60 characters, no “@” and cannot start with “role:”."
      )

  def describe({:invitation_limit, limit}, _),
    do:
      dngettext(
        "errors",
        "This network may send %{count} invitation a day, and it has. Try again tomorrow.",
        "This network may send %{count} invitations a day, and it has. Try again tomorrow.",
        limit
      )

  def describe(:not_pending, _), do: dgettext("errors", "That invitation is no longer pending.")
  def describe({:not_found, _, _}, _), do: dgettext("errors", "Not found.")
  def describe(:not_found, _), do: dgettext("errors", "Not found.")
  def describe(_other, _), do: dgettext("errors", "The action could not be completed.")
end
