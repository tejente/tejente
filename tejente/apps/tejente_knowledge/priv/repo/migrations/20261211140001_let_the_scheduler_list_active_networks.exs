defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.LetTheSchedulerListActiveNetworks do
  use Ecto.Migration

  # The scheduler (ADR-033) lists the active networks before it runs for any of them: the second
  # read across networks, like the embedding models. SELECT only, behind `app.instance`.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE POLICY instance_networks ON knowledge.network_status FOR SELECT
      USING (current_setting('app.instance', true) = 'on')
    """
  end

  # contract: rolling back the first release of the scheduler; nothing lists networks yet
  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP POLICY instance_networks ON knowledge.network_status"
  end
end
