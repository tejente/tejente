defmodule Tejente.Shared.AuthorizationTest do
  use ExUnit.Case, async: true

  alias Tejente.Shared.{Actor, Authorization}

  defmodule SomePermissions do
    use Tejente.Shared.Permissions, ~w(shop.product.create shop.product.rename)
  end

  defmodule MixedPermissions do
    use Tejente.Shared.Permissions,
      public: ~w(shop.stock.adjust),
      internal: ~w(shop.stock.recount)
  end

  test "a user needs the permission" do
    actor = Actor.user("u1", ["shop.product.create"])
    assert :ok = Authorization.authorize(actor, "shop.product.create")

    assert {:error, {:forbidden, "shop.product.rename"}} =
             Authorization.authorize(actor, "shop.product.rename")
  end

  test "an agent is limited to its key's permissions and keeps its owner" do
    actor = Actor.agent("k1", "u1", ["shop.product.create"])
    assert Authorization.allowed?(actor, "shop.product.create")
    refute Authorization.allowed?(actor, "shop.product.rename")
    assert Actor.principal_id(actor) == "u1"
  end

  test "system and :all are allowed everything; anonymous and nil nothing" do
    assert :ok = Authorization.authorize(Actor.system(), "any.thing.do")
    assert :ok = Authorization.authorize(Actor.user("admin", :all), "any.thing.do")
    assert {:error, {:forbidden, _}} = Authorization.authorize(Actor.anonymous(), "any.thing.do")
    assert {:error, {:forbidden, _}} = Authorization.authorize(nil, "any.thing.do")
    assert {:error, {:forbidden, _}} = Authorization.authorize(%{id: "fake"}, "any.thing.do")
  end

  test "permissions modules declare and fetch at compile time" do
    assert SomePermissions.permissions() == ~w(shop.product.create shop.product.rename)
    assert SomePermissions.fetch!("shop.product.create") == "shop.product.create"
    assert_raise ArgumentError, fn -> SomePermissions.fetch!("shop.product.delete") end

    assert Tejente.Shared.Permissions.all([SomePermissions, SomePermissions]) ==
             ~w(shop.product.create shop.product.rename)
  end

  test "internal permissions are declared apart and are not delegable" do
    assert SomePermissions.internal_permissions() == []
    assert MixedPermissions.permissions() == ~w(shop.stock.adjust shop.stock.recount)
    assert MixedPermissions.internal_permissions() == ~w(shop.stock.recount)
    assert MixedPermissions.fetch!("shop.stock.recount") == "shop.stock.recount"

    assert Tejente.Shared.Permissions.internal([SomePermissions, MixedPermissions]) ==
             ~w(shop.stock.recount)
  end

  test "permission names must be <ctx>.<aggregate>.<verb>" do
    assert Tejente.Shared.Permissions.valid?("catalog.product.create")
    refute Tejente.Shared.Permissions.valid?("catalog.product")
    refute Tejente.Shared.Permissions.valid?("Catalog.Product.Create")

    assert_raise ArgumentError, ~r/invalid permission/, fn ->
      defmodule Bad do
        use Tejente.Shared.Permissions, ["bad"]
      end
    end
  end
end
