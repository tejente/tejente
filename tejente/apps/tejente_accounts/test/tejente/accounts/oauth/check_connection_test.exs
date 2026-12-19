defmodule Tejente.Accounts.OAuth.CheckConnectionTest do
  # MC18: the listen token of an OAuth agent stops working when its connection is revoked.
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.OAuth.{CheckConnection, EctoRepository, RecordConnection}

  @user_id "7c1f1a52-8e44-4f56-a04e-2b0f6a0c9a11"

  defmodule Clock do
    @moduledoc false
    def utc_now, do: ~U[2026-12-15 12:00:00.000000Z]
  end

  defp deps, do: %{repository: EctoRepository, clock: Clock}

  setup do
    {:ok, %{id: id}} =
      RecordConnection.run(
        %{
          user_id: @user_id,
          network: "red-de-pruebas",
          client_id: "client-1",
          client_name: "Muse",
          scopes: ["read"]
        },
        deps()
      )

    {:ok, id: id}
  end

  defp check(ctx, overrides \\ %{}) do
    %{connection_id: ctx.id, user_id: @user_id, network: "red-de-pruebas"}
    |> Map.merge(overrides)
    |> CheckConnection.run(deps())
  end

  test "MC18 a live connection says its client and scopes", ctx do
    assert {:ok, %{client_id: "client-1", client_name: "Muse", scopes: ["read"]}} = check(ctx)
  end

  test "MC18 a revoked, unknown or foreign connection is invalid", ctx do
    for wrong <- [
          %{connection_id: Ecto.UUID.generate()},
          %{connection_id: "nope"},
          %{connection_id: nil},
          %{user_id: Ecto.UUID.generate()},
          %{user_id: nil},
          %{network: "red-b"}
        ] do
      assert {:error, :invalid_token} = check(ctx, wrong), inspect(wrong)
    end

    EctoRepository.revoke_connections(@user_id, "red-de-pruebas", "client-1", Clock.utc_now())
    assert {:error, :invalid_token} = check(ctx)
  end
end
