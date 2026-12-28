defmodule Tejente.Networks.Postgres.FirstAreaTest do
  # ON41: the network and its first area are stored together or not at all.
  use Tejente.Networks.Test.DataCase, async: false

  alias Tejente.Networks.Networks.Application.{ChangeRegistration, CreateNetwork, OpenNetwork}
  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository, as: Networks
  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository, as: Settings
  alias Tejente.Networks.Test.{AiSpend, RegistrationConditions}
  alias Tejente.Shared.Actor

  @moduletag :postgres
  @instance Actor.user("root", ~w(networks.registration.manage networks.network.create))

  defmodule Nobody do
    def platform?(_user_id), do: false
  end

  # the catalog is written after the settings
  defmodule BrokenRoles do
    def save(_role), do: {:error, :broken}
  end

  defp deps do
    :tejente_networks
    |> Tejente.Shared.Deps.fetch(Tejente.Networks.Networks)
    |> Map.merge(%{
      registration_conditions: RegistrationConditions,
      platform_accounts: Nobody,
      ai_spend: AiSpend
    })
  end

  defp nothing_left do
    assert Networks.list() == []
    assert Settings.search("estudio") == nil
  end

  test "ON41 a creation that fails leaves neither the network nor the area" do
    input = %{actor: @instance, id: "estudio", name: "Estudio", first_area: "First."}
    broken = Map.put(deps(), :roles, BrokenRoles)

    assert {:error, :broken} = CreateNetwork.run(input, broken)
    nothing_left()
  end

  test "ON41 an open registration that fails leaves neither the network nor the area" do
    {:ok, _} = ChangeRegistration.run(%{actor: @instance, open: true}, deps())

    input = %{
      actor: Actor.user("u-ana", []),
      id: "estudio",
      name: "Estudio",
      actor_id: "ana",
      member_name: "Ana",
      secret: "sk-or-v1-0123456789abcdef-wxyz",
      test: fn _ -> :ok end,
      first_area: "First."
    }

    assert {:error, :broken} = OpenNetwork.run(input, Map.put(deps(), :roles, BrokenRoles))
    nothing_left()
  end
end
