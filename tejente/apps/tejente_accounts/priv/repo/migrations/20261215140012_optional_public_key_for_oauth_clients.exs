defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.OptionalPublicKeyForOauthClients do
  use Ecto.Migration

  # Boruta's own migration (OAuth server, request 12); its tables are `oauth_*` in the default schema.
  use Boruta.Migrations.OptionalPublicKeyForOauthClients
end
