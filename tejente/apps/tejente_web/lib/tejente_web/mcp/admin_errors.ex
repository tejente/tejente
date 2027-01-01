defmodule TejenteWeb.Mcp.AdminErrors do
  @moduledoc """
  The errors of the network-admin use cases (`networks` context) as a tool error the model can read
  (ADR-035). They are tuples and atoms from that context, not `DomainError`s, so `ToolKit.reply/2`
  would hide them as `internal_error`; this module names them. Anything unknown is logged by the
  tool kit and answered as an internal error, never echoed.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec render(term()) :: {String.t(), String.t()}
  def render(%DomainError{code: code, message: message}), do: {to_string(code), message}

  def render({:forbidden, :network_admin}),
    do: {"forbidden", "You are not an admin of this network."}

  # DS1: the level of visibility belongs to the owner of the area (and to the admin of the network). The
  # words never name the owner: to whoever is neither, an area they do not own does not exist.
  def render({:forbidden, :area_visibility}),
    do:
      {"forbidden",
       "Only the owner of the area or an admin of this network may set its visibility. The level is " <>
         "never set by whoever asks."}

  def render({:visibility_alone, others}),
    do:
      {"invalid_input",
       "visibility travels alone in manage_areas update: send one call with visibility, and another " <>
         "with #{Enum.map_join(others, ", ", &input_name/1)}."}

  def render(:stale_settings),
    do:
      {"stale_settings",
       "The area settings changed since you read them: call manage_areas list again and retry."}

  def render({:invalid_areas, problems}) when is_list(problems),
    do: {"invalid_areas", Enum.join(problems, "; ")}

  def render({:role_not_in_catalog, roles}),
    do:
      {"role_not_in_catalog",
       "Not in this network's catalog of roles: " <>
         Enum.join(roles, ", ") <>
         ". Create it first with role action create (name and requestId), then use its id; " <>
         "role action list shows the catalog."}

  def render({:role_archived, roles}),
    do:
      {"role_archived",
       "Archived, so it cannot be given or changed: " <>
         Enum.join(roles, ", ") <> ". role action get still reads it."}

  def render({:invalid_matrix, reason}), do: {"invalid_matrix", matrix_problem(reason)}

  def render(:duplicate_request),
    do: {"duplicate_request", "That requestId already did something else: send a new one."}

  def render({:invalid, Tejente.Networks.Roles.Domain.Role, :reason}),
    do: {"invalid_reason", "reason says why the role is archived: it cannot be empty."}

  def render({:invalid, Tejente.Networks.Roles.Domain.Role, :template}),
    do: {"invalid_template", "template is admin, member, reader or external_collaborator."}

  def render({:role_in_use, %{members: members, areas: areas, invitations: invitations}}),
    do:
      {"role_in_use",
       "That role is still in use, so it is neither deleted nor archived. " <>
         use_phrase("held by", members) <>
         use_phrase("answered for by the areas", areas) <>
         use_phrase("carried by open invitations to", invitations) <>
         "Take it away from them first."}

  def render({:already_exists, Tejente.Networks.Roles.Domain.Role, id}),
    do: {"role_exists", "The catalog already has a role with that name: #{id}."}

  def render({:not_found, Tejente.Networks.Roles.Domain.Role, id}),
    do: {"not_found", "There is no role #{id} in the catalog (role action list)."}

  def render({:invalid, Tejente.Networks.Roles.Domain.Role, :name}),
    do:
      {"invalid_name",
       "The name of a role has 1 to 60 characters and at least a letter or a digit: its id comes from it."}

  def render({:invalid, Tejente.Networks.Roles.Domain.Role, :description}),
    do: {"invalid_description", "The description of a role has at most 500 characters."}

  def render({:already_created, actor_id}),
    do:
      {"already_created",
       "#{actor_id} is already a member with that e-mail, so there is nothing to create. If the earlier " <>
         "answer was joined, they sign in with their own password, which was not touched. Only if it was " <>
         "created and the temporary password was lost (it is shown once and not stored), member " <>
         "reset_password (actorId, confirm) gives a new one."}

  def render(:already_member),
    do:
      {"already_member",
       "That person already belongs to this network (member list shows the e-mails). They sign in with " <>
         "their password; only if they lost it use member reset_password."}

  # AUTH21: the words say nothing about why
  def render(:account_not_eligible),
    do: {"account_not_eligible", "This account cannot be a member of the network."}

  def render(:email_taken),
    do: {"email_taken", "That e-mail has just been registered: send the call again."}

  def render({:forbidden, :user_in_other_networks}),
    do:
      {"user_in_other_networks",
       "You cannot reset this person's password: they are also in other networks. They recover it by " <>
         "e-mail from the sign-in page; if the installation sends no mail, it has to be configured first."}

  def render({:forbidden, :instance_account}),
    do:
      {"instance_account",
       "That account has a role on the instance, so you cannot reset its password: its owner recovers it " <>
         "by e-mail from the sign-in page."}

  def render(:own_account),
    do:
      {"own_account",
       "You cannot reset your own password over MCP: change it in your account settings in the web."}

  def render({:not_found, :agent, id}), do: {"not_found", "There is no agent #{id}."}

  def render(:name_taken), do: {"name_taken", "Another member already goes by that name."}
  def render(:not_member), do: {"forbidden", "You are not a member of this network."}
  def render(:last_admin), do: {"last_admin", "A network must keep at least one admin."}

  def render({:last_admin, :expiring}),
    do:
      {"last_admin",
       "The network cannot have a single admin with an end date: it would be left without an admin when " <>
         "it ends. Grant role:admin without until, or keep another admin that outlasts it."}

  def render({:last_admin, :self}),
    do:
      {"last_admin",
       "You cannot take role:admin away from yourself while no other admin that does not expire remains: " <>
         "grant role:admin to another member first."}

  def render({:last_admin, :revoking}),
    do:
      {"last_admin",
       "That would leave the network without an active admin: the network always keeps at least one " <>
         "role:admin holder that does not expire. Grant role:admin to another member first."}

  def render({:last_admin, :removing}),
    do:
      {"last_admin",
       "Removing this member would leave the network without an active admin: grant role:admin to " <>
         "another member first."}

  def render(:admin_role_protected),
    do:
      {"admin_role_protected",
       "The admin role cannot be archived: the network always needs role:admin. Archive or leave alone " <>
         "another role instead."}

  def render({:invalid, Tejente.Networks.Memberships.Domain.Membership, :until}),
    do:
      {"invalid_until",
       "until must be a future ISO 8601 date-time such as 2027-03-31T00:00:00Z. Leave it out for a role " <>
         "that does not expire."}

  def render({:invalid, Tejente.Networks.Memberships.Domain.Membership, :reason}),
    do:
      {"invalid_reason",
       "reason must be a text of at most 500 characters, and it is required to grant role:admin (with " <>
         "role assign, or with member update when it adds role:admin; prefer role assign): say why the role is " <>
         "granted or revoked."}

  # OR6: a network born from open registration
  def render({:invitation_limit, limit}),
    do:
      {"invitation_limit",
       "This network may send #{limit} invitations in 24 hours, sent again included, and it has. Try later."}

  def render(:not_pending), do: {"not_pending", "That invitation is no longer pending."}

  def render({:awaiting_member, actor_id}),
    do:
      {"awaiting_member",
       "That e-mail belongs to “#{actor_id}”, a member of this network who has not joined yet. They keep " <>
         "that actor id and cannot be invited under another one."}

  def render(:actor_taken), do: {"actor_taken", "That actor name is taken or promised."}
  def render(:actor_reserved), do: {"actor_reserved", "That actor name is reserved for ever."}

  def render(:invalid_id), do: {"invalid_id", "The area id must be a slug (a-z, 0-9, -)."}

  def render(:id_too_long),
    do: {"id_too_long", "The id of a new area has at most 200 characters."}

  def render(:reserved_id),
    do: {"reserved_id", "That area id was retired and is reserved for ever."}

  def render(:duplicate_id), do: {"duplicate_id", "An area with that id already exists."}
  def render(:parent_not_found), do: {"parent_not_found", "The parent area does not exist."}
  def render(:parent_retiring), do: {"parent_retiring", "The parent area is being retired."}

  def render(:too_deep),
    do: {"too_deep", "Areas are at most 5 levels deep."}

  def render(:invalid_owner),
    do:
      {"invalid_owner",
       "The owner and the steward must be roles written role:<slug>, for example role:admin. " <>
         "Any slug is accepted; manage_areas list shows those in use and who holds them."}

  def render(:invalid_description),
    do: {"invalid_description", "The description is a text of at most 1000 characters."}

  def render(:immutable_field),
    do: {"immutable_field", "The id, the parent and the status of an area never change."}

  def render(:unknown_field),
    do: {"unknown_field", "Only owner, steward, policy and description may change."}

  def render(:retiring), do: {"retiring", "That area is being retired."}
  def render(:has_children), do: {"has_children", "Retire or move its sub-areas first."}
  def render(:not_retiring), do: {"not_retiring", "That area is not being retired."}

  def render({:confirmation_required, id}),
    do: {"confirmation_required", "Write #{id} in confirm to do this. It cannot be undone."}

  def render({:not_found, :area, id}), do: {"not_found", "There is no area #{id}."}
  def render({:not_found, :member, id}), do: {"not_found", "There is no member #{id}."}
  def render({:not_found, aggregate, id}), do: {"not_found", "There is no #{aggregate} #{id}."}
  def render(:not_found), do: {"not_found", "It does not exist."}

  def render({:invalid, Tejente.Networks.AdminLog.Application.ListAdminLog, :limit}),
    do: {"invalid_limit", "limit must be between 1 and 100."}

  # The code keeps its name; the message names the field as the tool input spells it.
  def render({:invalid, _module, field}),
    do:
      {"invalid_" <> to_string(field),
       "#{input_name(field)} is missing or not valid: send it once, with one value."}

  def render({:network_deleted, id}), do: {"network_deleted", "Network #{id} was deleted."}
  def render({:network_suspended, id}), do: {"network_suspended", "Network #{id} is suspended."}

  def render({:permissions_not_held, []}), do: {"forbidden", "You do not hold that permission."}

  def render({:permissions_not_held, permissions}),
    do: {"forbidden", "You do not hold: " <> Enum.join(permissions, ", ")}

  def render(_other),
    do: {"internal_error", "The server could not complete the request"}

  defp matrix_problem({:unknown_area, ids}),
    do:
      "There is no area #{Enum.join(ids, ", ")}: area (in matrix, set or unset) is an id that " <>
        "manage_areas list shows."

  defp matrix_problem({:duplicate_entry, area}),
    do: "#{area} is named twice for the same thing: send one entry per area."

  defp matrix_problem({:empty_entry, area}),
    do: "set of #{area} needs level, visibility or both."

  defp matrix_problem({:invalid_level, area}),
    do: "level of #{area} is read, propose, write, decide or owner."

  defp matrix_problem({:invalid_visibility, area}),
    do: "visibility of #{area} is invisible, discoverable or open."

  defp matrix_problem({:invalid_what, area}), do: "what of #{area} is level or visibility."

  defp matrix_problem({:granted, area, level, :area}),
    do:
      "The configuration of #{area} gives this role #{level}, as its owner or audience, so role " <>
        "cannot lower or remove it. Change the area with manage_areas."

  defp matrix_problem({:granted, area, level, :template}),
    do:
      "The template of this role gives it #{level} in #{area}, so role cannot lower or remove it. " <>
        "Use another role."

  # RP14: a sub-area only restricts its parent; the answer names the parent and what it gives
  defp matrix_problem({:above_parent, area, parent, level}),
    do:
      "#{area} is a sub-area of #{parent}, which gives this role #{level || "no access"}: a sub-area " <>
        "only restricts, so set at most that level in #{area}, or raise #{parent} first " <>
        "(in the same update is fine)."

  defp matrix_problem({:visibility_above_parent, area, parent, visibility}),
    do:
      "#{area} is a sub-area of #{parent}, whose visibility is #{visibility}: a sub-area cannot be " <>
        "more open (open > discoverable > invisible). Open #{parent} first, or keep #{area} closed."

  defp use_phrase(_what, []), do: ""
  defp use_phrase(what, names), do: what <> " " <> Enum.join(names, ", ") <> ". "

  defp input_name(:role_id), do: "roleId"
  defp input_name(:area_id), do: "areaId (or id)"
  defp input_name(:actor_id), do: "actorId"
  defp input_name(:request_id), do: "requestId"
  defp input_name(:invitation_id), do: "invitationId"
  defp input_name(field), do: to_string(field)
end
