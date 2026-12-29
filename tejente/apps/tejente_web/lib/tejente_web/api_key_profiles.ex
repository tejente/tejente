defmodule TejenteWeb.ApiKeyProfiles do
  @moduledoc """
  Profiles of the API key screen and of OAuth consent (ADR-034, ADR-035, AK1): `read`, `full` and
  `custom`.

  `read` and `custom` store the expanded list of capabilities, never a profile name; the label is
  derived from the stored permissions. `full` stores no list: the key (or the OAuth `full` scope)
  acts with whatever its owner may do in the network at each call (`Roles.full_permissions/1`).
  The old `write` and `write + decide` presets are no longer offered; `permissions/2` still
  knows them (and the `write`/`decide` OAuth scopes still mean what they did), and a stored key
  with such a list is labelled custom. `audit` is only available in the custom profile (the
  domain still requires `role:auditor`). Configuring the network (`networks.area.manage`,
  `networks.member.manage`) is only in the custom profile's "Red" group: the domain
  still checks the membership `admin` flag on every call. `knowledge.skill.govern` is in no preset either:
  the custom profile offers it to who holds it by a role and to the admins of the network (SS14).
  `knowledge.entity.trust` gives nothing any more (ADR-144): declared, so that stored keys go on working,
  and offered in no group.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Networks.Memberships.Application.Permissions, as: MemberPermissions
  alias Tejente.Networks.Roles.Application.Permissions, as: RolePermissions
  alias Tejente.Networks.Settings.Application.Permissions, as: AreaPermissions

  @area_read Permissions.fetch!("knowledge.area.read")
  @claim_read Permissions.fetch!("knowledge.claim.read")
  @claim_audit Permissions.fetch!("knowledge.claim.audit")
  @claim_explore Permissions.fetch!("knowledge.claim.explore")
  @claim_propose Permissions.fetch!("knowledge.claim.propose")
  @claim_decide Permissions.fetch!("knowledge.claim.decide")
  @claim_dispute Permissions.fetch!("knowledge.claim.dispute")
  @claim_ingest Permissions.fetch!("knowledge.claim.ingest")
  @claim_subscribe Permissions.fetch!("knowledge.claim.subscribe")
  @gap_report Permissions.fetch!("knowledge.gap.report")
  @document_read Permissions.fetch!("knowledge.document.read")
  @document_write Permissions.fetch!("knowledge.document.write")
  @handoff_read Permissions.fetch!("knowledge.handoff.read")
  @handoff_write Permissions.fetch!("knowledge.handoff.write")
  @graph_link Permissions.fetch!("knowledge.graph.link")
  @entity_read Permissions.fetch!("knowledge.entity.read")
  @entity_write Permissions.fetch!("knowledge.entity.write")
  @entity_trust Permissions.fetch!("knowledge.entity.trust")
  @pointer_read Permissions.fetch!("knowledge.pointer.read")
  @pointer_write Permissions.fetch!("knowledge.pointer.write")
  @secret_read Permissions.fetch!("knowledge.secret.read")
  @secret_write Permissions.fetch!("knowledge.secret.write")
  @workflow_read Permissions.fetch!("knowledge.workflow.read")
  @workflow_write Permissions.fetch!("knowledge.workflow.write")
  @access_read Permissions.fetch!("knowledge.access.read")
  @access_write Permissions.fetch!("knowledge.access.write")
  @skill_read Permissions.fetch!("knowledge.skill.read")
  @skill_write Permissions.fetch!("knowledge.skill.write")
  @skill_govern Permissions.fetch!("knowledge.skill.govern")
  @work_read Permissions.fetch!("knowledge.work.read")
  @work_write Permissions.fetch!("knowledge.work.write")
  @pending_read Permissions.fetch!("knowledge.pending.read")

  # Network administration through MCP (ADR-035): never in the read or write presets, only picked one by
  # one; the membership `admin` flag still decides on every call.
  @area_manage AreaPermissions.fetch!("networks.area.manage")
  @member_manage MemberPermissions.fetch!("networks.member.manage")
  @network [@area_manage, @member_manage]
  # Role cards and their matrix (RP9): picked one by one in the custom profile, in the same group. In no
  # OAuth scope either, so no connection that exists gains them.
  @role_read RolePermissions.fetch!("networks.role.read")
  @role_write RolePermissions.fetch!("networks.role.write")
  @roles [@role_read, @role_write]
  @member_read MemberPermissions.fetch!("networks.member.read")

  # Requested secrets (ADR-104): in the custom profile, picked one by one, and in neither the read nor the
  # write preset or OAuth scope. Two kinds of connection that exist do gain them, because they follow what
  # their owner may do: `full` API keys and OAuth connections granted the `full` scope.
  @secrets [@secret_read, @secret_write]

  @read [
    @area_read,
    @claim_read,
    @claim_explore,
    @document_read,
    @handoff_read,
    @member_read,
    @work_read,
    @skill_read,
    @entity_read,
    @pointer_read,
    @access_read,
    @pending_read,
    @workflow_read
  ]

  @write @read ++
           [
             @claim_propose,
             @claim_dispute,
             @claim_ingest,
             @claim_subscribe,
             @gap_report,
             @graph_link,
             @document_write,
             @handoff_write,
             @work_write,
             @skill_write,
             @entity_write,
             @pointer_write,
             @access_write,
             @workflow_write
           ]

  # The administrator's: only picked one by one, in the custom profile, like `decide` and `audit`; the key screen
  # offers each only to who holds it, and the governing of the network skill also to the network's admins.
  @all Enum.sort(
         @write ++
           [@claim_decide, @claim_audit, @entity_trust, @skill_govern] ++
           @secrets ++ @network ++ @roles
       )

  # The words are written on each call: the language is the one of the process (I18N3).
  defp labels do
    %{
      @area_read => gettext("View areas"),
      @claim_read => gettext("View claims"),
      @claim_explore => gettext("Explore"),
      @claim_propose => gettext("Propose"),
      @claim_decide => gettext("Decide"),
      @claim_dispute => gettext("Dispute"),
      @claim_ingest => gettext("Import documents"),
      @claim_subscribe => gettext("Follow changes"),
      @claim_audit => gettext("Audit queries"),
      @gap_report => gettext("Register questions"),
      @graph_link => gettext("Link"),
      @area_manage => gettext("Configure areas"),
      @member_manage => gettext("Manage members"),
      @member_read => gettext("View members"),
      @role_read => gettext("View roles"),
      @role_write => gettext("Manage roles"),
      @document_read => gettext("Read documents"),
      @document_write => gettext("Deposit documents"),
      @handoff_read => gettext("Read handoffs"),
      @handoff_write => gettext("Send handoffs"),
      @work_read => gettext("View work"),
      @work_write => gettext("Manage work"),
      @skill_read => gettext("View skills"),
      @skill_write => gettext("Publish skills"),
      @skill_govern => gettext("Change the house rules of the network skill"),
      @entity_read => gettext("View entities"),
      @entity_write => gettext("Manage entities"),
      @entity_trust => gettext("Declare trusted systems"),
      @pointer_read => gettext("View pointers"),
      @pointer_write => gettext("Manage pointers"),
      @access_read => gettext("View access requests"),
      @access_write => gettext("Ask for access"),
      @pending_read => gettext("View what is pending"),
      @secret_read => gettext("View secrets sent and asked for"),
      @secret_write => gettext("Ask for secrets and cancel them"),
      @workflow_read => gettext("View workflows"),
      @workflow_write => gettext("Manage workflows")
    }
  end

  defp group_list do
    [
      {gettext("Areas"), [@area_read]},
      {gettext("Claims"),
       [
         @claim_read,
         @claim_explore,
         @claim_propose,
         @claim_dispute,
         @claim_ingest,
         @claim_subscribe,
         @claim_decide,
         @claim_audit
       ]},
      {gettext("Graph"), [@graph_link]},
      {gettext("Questions"), [@gap_report]},
      {gettext("Documents"), [@document_read, @document_write]},
      {gettext("Handoffs"), [@handoff_read, @handoff_write]},
      {gettext("Work"), [@work_read, @work_write]},
      {gettext("Workflows"), [@workflow_read, @workflow_write]},
      {gettext("Skills"), [@skill_read, @skill_write, @skill_govern]},
      {gettext("Entities"), [@entity_read, @entity_write]},
      {gettext("Pointers"), [@pointer_read, @pointer_write]},
      {gettext("Secrets"), @secrets},
      {gettext("Access requests"), [@access_read, @access_write]},
      {gettext("Pending"), [@pending_read]},
      {gettext("Members"), [@member_read]},
      {gettext("Network"), @network ++ @roles}
    ]
  end

  @doc "The options of the selector, in display order."
  def options do
    [
      %{
        id: "read",
        label: pgettext("key profile", "Read"),
        description: gettext("Consult, search and explore. It changes nothing.")
      },
      %{
        id: "full",
        label: pgettext("key profile", "Full"),
        description:
          gettext(
            "Everything you can do in this network, now and when your roles change. Never the internal things or the administration of the instance."
          )
      },
      %{
        id: "custom",
        label: pgettext("key profile", "Custom"),
        description: gettext("Choose the permissions one by one.")
      }
    ]
  end

  @doc """
  What the OAuth scopes mean (request 12, O7): `read` is the read preset; `write` adds the write preset;
  `decide` adds the right to decide on top of what is there; `admin` adds the network administration
  capabilities (the membership admin flag still decides on every call). `full` (AK1) expands to no list
  here: the web asks `full_scope?/1` and `FindActorByToken` follows the owner. Unknown scopes mean nothing.
  """
  @spec for_scopes([String.t()]) :: [String.t()]
  def for_scopes(scopes) do
    if "full" in scopes, do: [], else: expand_scopes(MapSet.new(scopes))
  end

  @doc "Whether the scopes ask for the `full` profile (AK1): the actor follows its owner at every call."
  @spec full_scope?([String.t()]) :: boolean()
  def full_scope?(scopes), do: "full" in scopes

  defp expand_scopes(scopes) do
    base = if "write" in scopes, do: @write, else: @read
    decide = if "decide" in scopes, do: [@claim_decide], else: []
    admin = if "admin" in scopes, do: @network, else: []

    if scopes |> MapSet.intersection(MapSet.new(~w(read write decide admin))) |> MapSet.size() ==
         0,
       do: [],
       else: Enum.sort(Enum.uniq(base ++ decide ++ admin))
  end

  @doc "Every declared knowledge capability, sorted."
  def all, do: @all

  @doc "The permissions a profile stores; `custom` is the caller's selection."
  def permissions("read", _decide), do: @read
  def permissions("full", _decide), do: []
  def permissions("write", true), do: Enum.sort(@write ++ [@claim_decide])
  def permissions("write", _decide), do: @write
  def permissions("custom", _decide), do: []

  @doc "Whether every permission of the profile is in `grantable`."
  def available?("custom", _grantable), do: true
  def available?("full", _grantable), do: true

  def available?(profile, grantable) do
    Enum.all?(permissions(profile, false), &(&1 in grantable))
  end

  @doc """
  The profile of a key: `:full` when the key is full, `:read` for the read list, `:custom` for anything
  else, the old write presets included.
  """
  def label(permissions, full? \\ false)
  def label(_permissions, true), do: :full

  def label(permissions, false) do
    if Enum.sort(permissions) == Enum.sort(@read), do: :read, else: :custom
  end

  @doc "The profile of an OAuth connection, from its scopes (CN4): `:full`, `:read` or `:custom`."
  @spec scopes_label([String.t()]) :: :full | :read | :custom
  def scopes_label(scopes) do
    cond do
      full_scope?(scopes) -> :full
      Enum.sort(for_scopes(scopes)) == Enum.sort(@read) -> :read
      true -> :custom
    end
  end

  @doc "The words shown in the preview, in a stable order."
  def words(permissions) do
    for permission <- @all, permission in permissions do
      labels() |> Map.fetch!(permission) |> String.downcase()
    end
  end

  @doc "The checkbox groups of the custom profile, keeping only what the user may delegate."
  def groups(grantable) do
    for {name, permissions} <- group_list(),
        available = Enum.filter(permissions, &(&1 in grantable)),
        available != [],
        do: {name, available}
  end

  @doc "The label of one permission, in the language of the process."
  def permission_label(permission), do: Map.get(labels(), permission, permission)

  @doc "The permissions behind `decide` and `audit`, for the help texts."
  def decide_permission, do: @claim_decide
  def audit_permission, do: @claim_audit
end
