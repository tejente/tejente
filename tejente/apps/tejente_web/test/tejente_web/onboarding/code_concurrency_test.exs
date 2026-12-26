defmodule TejenteWeb.Onboarding.CodeConcurrencyTest do
  # ON37, ON38: two submissions of one code that really overlap. Real connections.
  use ExUnit.Case, async: false

  alias Tejente.Networks.Networks.Application.{CreateNetwork, ListNetworks}
  alias Tejente.Shared.Actor
  alias TejenteWeb.Setup.Administrator
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers}

  setup_all do: McpHelpers.real_connections()

  setup do
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)

    on_exit(fn ->
      if mail,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, mail),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  defp at_once(funs), do: funs |> Enum.map(&Task.async/1) |> Task.await_many(30_000)

  test "ON37 ON38 two simultaneous uses of one code create one account" do
    Application.put_env(:tejente_web, TejenteWeb.Mail, adapter: TejenteWeb.Test.MailCapture)
    instance = AuthHelpers.create_user(["instance_admin"])

    {:ok, %{id: id, name: name}} =
      CreateNetwork.run(%{actor: instance.actor, id: "estudio", name: "estudio", first: true})

    email = McpHelpers.unique("admin") <> "@example.com"

    {:ok, %{request_id: request_id, delivery: %{code: code}}} =
      Tejente.Accounts.Users.Application.RequestEmailCode.run(%{email: email, ip: "203.0.113.5"})

    params = %{
      "name" => "Ana",
      "email" => email,
      "password" => "correct horse battery",
      "terms" => "true",
      "legal_shown" => TejenteWeb.Test.LegalHelpers.shown(),
      "request_id" => request_id,
      "code" => code
    }

    network = %{id: id, name: name}

    results =
      at_once(
        for _ <- 1..4,
            do: fn -> Administrator.create_own(instance.actor, network, params) end
      )

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert {:ok, [%{members: 1}]} = ListNetworks.run(%{actor: Actor.system()})
  end
end
