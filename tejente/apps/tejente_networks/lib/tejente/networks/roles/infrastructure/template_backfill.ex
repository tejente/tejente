defmodule Tejente.Networks.Roles.Infrastructure.TemplateBackfill do
  @moduledoc """
  RP4: gives the template roles to every network that is not deleted. A template is skipped when the network
  already has a role with that id or name, or when the id is already in use (a member, an invitation, or an
  area as owner, steward, delegate or audience): a role somebody holds or an area names must not gain what a
  template grants. So nobody gains anything, and running it again adds nothing.
  """
  alias Tejente.Networks.Roles.Domain.Templates
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @sql """
  INSERT INTO networks.roles
    (network_id, id, name, description, template, area_scope, area_level, inserted_at, updated_at)
  SELECT n.id, $1, $2::text, $3, $4, $5, $6, now(), now()
    FROM networks.networks n
   WHERE n.status <> 'deleted'
     AND NOT EXISTS (
       SELECT 1 FROM networks.roles r
        WHERE r.network_id = n.id AND (r.id = $1 OR lower(r.name) = lower($2::text)))
     AND NOT EXISTS (
       SELECT 1 FROM networks.memberships m WHERE m.network_id = n.id AND $1 = ANY(m.roles))
     AND NOT EXISTS (
       SELECT 1 FROM networks.invitations i WHERE i.network_id = n.id AND $1 = ANY(i.roles))
     AND NOT EXISTS (
       SELECT 1 FROM networks.settings s
        WHERE s.network_id = n.id AND strpos(s.areas::text, '"' || $1 || '"') > 0)
  ON CONFLICT DO NOTHING
  """

  @doc "Runs it with `repo` (the migration passes its own); returns the number of roles added."
  @spec run(module()) :: non_neg_integer()
  def run(repo \\ Repo) do
    Enum.reduce(Templates.all(), 0, fn t, added ->
      scope = t.scope && Atom.to_string(t.scope)

      %{num_rows: n} =
        repo.query!(@sql, [t.id, t.name, t.description, t.template, scope, t.level])

      added + n
    end)
  end
end
