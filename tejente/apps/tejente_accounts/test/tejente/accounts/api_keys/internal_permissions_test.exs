defmodule Tejente.Accounts.ApiKeys.Application.InternalPermissionsTest do
  # not async: swaps the global `config :tejente_shared, Tejente.Shared.Permissions`
  use ExUnit.Case, async: false

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Accounts.Test.{Deps, Generators}
  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Shared.Actor

  defmodule OpsPermissions do
    use Tejente.Shared.Permissions,
      public: ~w(ops.outbox.manage),
      internal: ~w(ops.outbox.compact)
  end

  setup do
    previous = Application.get_env(:tejente_shared, Tejente.Shared.Permissions)
    Application.put_env(:tejente_shared, Tejente.Shared.Permissions, sources: [OpsPermissions])
    on_exit(fn -> Application.put_env(:tejente_shared, Tejente.Shared.Permissions, previous) end)
  end

  defp create(actor, permissions) do
    CreateApiKey.run(
      %{
        id: Generators.random_uuid(),
        name: "agent",
        permissions: permissions,
        network: "acme",
        actor: actor
      },
      Deps.api_keys()
    )
  end

  test "AUTH5 internal permissions cannot be delegated, not even by :all" do
    admin = Actor.user(Generators.random_uuid(), :all)

    assert {:error, {:permissions_not_delegable, ["ops.outbox.compact"]}} =
             create(admin, ~w(ops.outbox.manage ops.outbox.compact))

    assert {:ok, %{token: "ak_" <> _}} = create(admin, ~w(ops.outbox.manage))
    assert Roles.delegable_permissions() == ~w(ops.outbox.manage)
  end

  test "AUTH4 no role may grant an internal permission" do
    known = OpsPermissions.permissions()
    internal = OpsPermissions.internal_permissions()

    assert :ok =
             Roles.validate(%{"admin" => :all, "ops" => ~w(ops.outbox.manage)}, known, internal)

    assert {:error, [{"ops", "ops.outbox.compact"}]} =
             Roles.validate(%{"ops" => ~w(ops.outbox.compact)}, known, internal)
  end

  test "sources that are not compiled in are reported" do
    Application.put_env(:tejente_shared, Tejente.Shared.Permissions,
      sources: [OpsPermissions, Nope.Permissions]
    )

    assert Tejente.Shared.Permissions.missing_sources() == [Nope.Permissions]
    assert Tejente.Shared.Permissions.configured() == ~w(ops.outbox.compact ops.outbox.manage)
  end
end
