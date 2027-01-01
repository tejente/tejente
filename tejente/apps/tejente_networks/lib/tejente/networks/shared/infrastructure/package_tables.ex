defmodule Tejente.Networks.Shared.Infrastructure.PackageTables do
  @moduledoc """
  What the package of a network does with each table of the `networks` schema (NP3, ADR-156). A new table, or
  a new column in a table that travels, fails a test until it is declared here.
  """
  alias Tejente.Shared.NetworkPackage.Table

  @numbered "a number of a sequence of the instance: the lines are written in its order and numbered again"

  @doc "Every table of the schema, with the columns of the ones that travel."
  @spec tables() :: [Table.t()]
  def tables, do: travelling() ++ left_out()

  defp travels(table, reason, columns, options),
    do: Table.travels("networks." <> table, reason, [columns: columns] ++ options)

  # History numbered by a sequence shared by every network.
  defp history(table, reason, columns),
    do:
      travels(table, reason, "network_id " <> columns,
        left_out: %{"id" => @numbered},
        order: ["id"]
      )

  defp travelling do
    [
      travels(
        "networks",
        "the id and name of the network",
        "id name inserted_at updated_at onboarding_ended_at",
        order: ["id"],
        left_out: %{
          "status" => "whether it is open is the destination's to say",
          "own_ai_key_required" => "a condition of this instance on AI keys",
          "origin" => "how it was opened on this instance, a demo included",
          "opened_by" => "an account of this instance",
          "importing_job" => "an import of this instance"
        }
      ),
      travels(
        "settings",
        "the settings and the areas",
        "network_id areas retired_area_ids version show_member_emails email_document_notices
         description default_ttl default_level escalation_deadline expiry_warning
         pointer_freshness_days pointer_unanswered_days pointer_suggestion_threshold",
        order: ["network_id"],
        left_out: %{
          "llm" => "AI settings of this instance",
          "quotas" => "limits of this instance",
          "vault_prefix" => "where this instance keeps the files",
          "encryption_key_ref" => "which key of this instance seals them"
        }
      ),
      travels(
        "memberships",
        "members: actor id, name, kind, roles with end and reason, admin flag and e-mail",
        "network_id actor_id kind name roles role_until role_reason admin",
        order: ["actor_id"],
        added: %{
          "email" => "the e-mail of the account, which is how a member is known elsewhere",
          "waiting" => "whether they have not joined since an import of this network"
        },
        left_out: %{
          "user_id" => "an account of this instance: the e-mail travels in its place",
          "joined_at" => "when the member joined this instance",
          "wake_on_handoff" => "a preference about the agents connected to this instance"
        }
      ),
      travels("reserved_actors", "actor names that are never given again", "network_id actor_id",
        order: ["actor_id"]
      ),
      travels(
        "roles",
        "the roles",
        "network_id id name description inserted_at updated_at state template archived_at
         area_scope area_level",
        order: ["id"]
      ),
      travels(
        "role_area_levels",
        "what each role gives in each area",
        "network_id role_id area_id level",
        order: ["role_id", "area_id"]
      ),
      travels("area_visibility", "the visibility set by hand", "network_id area_id visibility",
        order: ["area_id"]
      ),
      history(
        "role_history",
        "the history of the roles",
        "role_id actor_id action reason changes request_id at"
      ),
      history(
        "role_assignment_history",
        "who was given and lost each role",
        "actor_id role_id action by reason until request_id at"
      ),
      history("admin_log", "the admin log", "at by event on reason detail source_id")
    ]
  end

  defp left_out do
    Enum.map(
      [
        {"invitations", "invitations of this instance, with the hashes of their links"},
        {"network_imports", "the imports of this instance, of no network"},
        {"awaiting_members",
         "members of an imported network: they travel as lines of networks.memberships"},
        {"mail_settings", "the mail server of the network and its password"},
        {"ai_keys", "the AI key of the network"},
        {"network_ai_credits", "AI credit granted by this instance"},
        {"network_expiries", "the expiry of a demo"},
        {"registration", "the open registration of the instance, of no network"},
        {"domain_events", "the outbox of events between contexts"},
        {"event_deliveries", "the deliveries of that outbox"}
      ],
      fn {table, reason} -> Table.left_out("networks." <> table, reason) end
    )
  end
end
