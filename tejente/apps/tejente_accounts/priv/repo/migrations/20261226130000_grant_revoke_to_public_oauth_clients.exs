defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.GrantRevokeToPublicOauthClients do
  use Ecto.Migration

  # OA10: the clients registered before were told of /oauth/revoke and lack the grant Boruta asks for. Data only;
  # running it again changes nothing. The code from before ignores the extra value, so `down` does nothing.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    UPDATE oauth_clients
    SET supported_grant_types = array_append(supported_grant_types, 'revoke'::varchar(255))
    WHERE public_revoke = true AND NOT ('revoke' = ANY (supported_grant_types))
    """
  end

  def down, do: :ok
end
