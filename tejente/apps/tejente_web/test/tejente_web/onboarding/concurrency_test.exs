defmodule TejenteWeb.Onboarding.ConcurrencyTest do
  # ON11, ON16: two submissions that really overlap. Real connections.
  use ExUnit.Case, async: false

  alias Tejente.Networks.Networks.Application.{CreateNetwork, ListNetworks}
  alias Tejente.Shared.Actor
  alias TejenteWeb.Setup.Administrator
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers}

  setup_all do: McpHelpers.real_connections()

  setup do
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)
    Application.put_env(:tejente_web, TejenteWeb.Mail, adapter: TejenteWeb.Mail.None)

    on_exit(fn ->
      if mail,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, mail),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  defp at_once(funs), do: funs |> Enum.map(&Task.async/1) |> Task.await_many(30_000)

  test "ON11 ON16 one network and one administrator, however many submit" do
    instance = AuthHelpers.create_user(["instance_admin"])

    results =
      at_once(
        for name <- ~w(estudio norte sur este) do
          fn ->
            CreateNetwork.run(%{actor: instance.actor, id: name, name: name, first: true})
          end
        end
      )

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert {:ok, [%{id: id, name: name}]} = ListNetworks.run(%{actor: Actor.system()})

    network = %{id: id, name: name}

    results =
      at_once(
        for n <- 1..4 do
          params = %{
            "name" => "Admin #{n}",
            "email" => McpHelpers.unique("admin") <> "@example.com",
            "password" => "correct horse battery",
            "terms" => "true",
            "legal_shown" => TejenteWeb.Test.LegalHelpers.shown()
          }

          fn -> Administrator.create_own(instance.actor, network, params) end
        end
      )

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &match?({:error, :not_needed}, &1)) == 3

    assert {:ok, [%{members: 1}]} = ListNetworks.run(%{actor: Actor.system()})
  end
end
