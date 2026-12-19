defmodule Tejente.Networks.Roles.Infrastructure.Backfill do
  @moduledoc """
  RO4: puts in the catalog of every network the roles already in use: those of its members, of its open
  invitations and of its areas (owner, steward and delegations). The name comes from the slug
  (`site-manager` → `Site manager`). Idempotent: a role already in the catalog is left as it is, so it can
  run twice (the migration runs it once; a test runs it again).
  """
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @sql """
  INSERT INTO networks.roles (network_id, id, name, inserted_at, updated_at)
  SELECT used.network_id,
         used.role,
         upper(left(replace(substr(used.role, 6), '-', ' '), 1)) ||
           substr(replace(substr(used.role, 6), '-', ' '), 2),
         now(),
         now()
  FROM (
    SELECT m.network_id, r AS role
      FROM networks.memberships m, unnest(m.roles) AS r
    UNION
    SELECT i.network_id, r
      FROM networks.invitations i, unnest(i.roles) AS r
     WHERE i.status = 'pending' AND i.expires_at > now()
    UNION
    SELECT s.network_id, a.area ->> 'owner'
      FROM networks.settings s, jsonb_array_elements(
             CASE WHEN jsonb_typeof(s.areas) = 'array' THEN s.areas ELSE '[]'::jsonb END) AS a(area)
    UNION
    SELECT s.network_id, a.area ->> 'steward'
      FROM networks.settings s, jsonb_array_elements(
             CASE WHEN jsonb_typeof(s.areas) = 'array' THEN s.areas ELSE '[]'::jsonb END) AS a(area)
    UNION
    SELECT s.network_id, d ->> 'to'
      FROM networks.settings s,
           jsonb_array_elements(
             CASE WHEN jsonb_typeof(s.areas) = 'array' THEN s.areas ELSE '[]'::jsonb END) AS a(area),
           jsonb_array_elements(
             CASE WHEN jsonb_typeof(a.area #> '{policy,delegations}') = 'array'
                  THEN a.area #> '{policy,delegations}' ELSE '[]'::jsonb END) AS d
  ) AS used
  WHERE used.role ~ '^role:[a-z0-9][a-z0-9-]*$'
  ON CONFLICT DO NOTHING
  """

  @doc "Runs the backfill with `repo` (the migration passes its own); returns the number of roles added."
  @spec run(module()) :: non_neg_integer()
  def run(repo \\ Repo) do
    %{num_rows: added} = repo.query!(@sql)
    added
  end
end
