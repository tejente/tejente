defmodule Tejente.Networks.NetworkMailTest do
  # ML5-ML7: the mail of a network: who may change it, what is kept and what is never told.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.AddMember

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    ExportNetwork,
    SuspendNetwork
  }

  alias Tejente.Networks.Settings.Application.{
    AnyNetworkMail,
    GetNetworkMail,
    LoadNetworkMail,
    RecordNetworkMailDelivery,
    RemoveNetworkMail,
    SaveNetworkMail
  }

  alias Tejente.Networks.Test.{Deps, FakeMailCipher}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.network.delete
                                  networks.network.export networks.network.suspend
                                  networks.membership.invite_first_admin))
  @secret "s3cret-passw0rd"
  @smtp %{
    provider: "smtp",
    from: "Estudio <red@estudio.es>",
    host: "smtp.estudio.es",
    port: "587",
    encryption: "starttls",
    username: "red",
    secret: @secret
  }
  @resend %{provider: "resend", from: "red@estudio.es", secret: "re_key_123"}

  defp world do
    deps = Deps.networks()

    for id <- ["estudio", "taller"] do
      {:ok, _} =
        CreateNetwork.run(%{actor: @instance, id: id, name: id, settings: %{areas: []}}, deps)
    end

    for {network, user, actor, admin} <- [
          {"estudio", "u-ana", "ana", true},
          {"estudio", "u-luis", "luis", false},
          {"taller", "u-eva", "eva", true}
        ] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: network,
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: [],
            admin: admin
          },
          deps
        )
    end

    deps
  end

  defp ana, do: Actor.user("u-ana", [])

  defp changes(deps),
    do:
      Enum.filter(deps.admin_log.list("estudio", %{limit: 20}), &(&1.event == "settings.changed"))

  defp input(extra, actor \\ ana()), do: Map.merge(%{actor: actor, network: "estudio"}, extra)
  defp ok(extra \\ @smtp), do: Map.put(extra, :test, fn _ -> :ok end)
  defp get(deps), do: GetNetworkMail.run(input(%{}), deps)

  defp load(deps, network \\ "estudio"),
    do: LoadNetworkMail.run(%{actor: Actor.system(), network: network}, deps)

  test "ML5 an administrator saves SMTP or Resend and reads everything but the secret" do
    deps = world()
    assert {:ok, nil} = get(deps)
    assert :ok = SaveNetworkMail.run(input(ok()), deps)

    assert {:ok, view} = get(deps)

    assert %{provider: "smtp", host: "smtp.estudio.es", port: 587, username: "red", secret?: true} =
             view

    refute inspect(view) =~ @secret
    refute Map.has_key?(view, :secret)

    assert :ok = SaveNetworkMail.run(input(ok(@resend)), deps)
    assert {:ok, %{provider: "resend", host: nil, username: nil, secret?: true}} = get(deps)
  end

  test "ML5 the secret is stored encrypted and tied to its network, and no log entry holds a value" do
    deps = world()
    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    stored = deps.mail_settings.get("estudio")
    refute stored.secret =~ @secret
    assert :error = FakeMailCipher.decrypt("taller", stored.secret)

    entries = changes(deps)

    assert [
             %{
               event: "settings.changed",
               by: "ana",
               detail: %{"mail" => "saved", "provider" => "smtp"}
             }
           ] = entries

    refute inspect(entries) =~ @secret
    refute inspect(entries) =~ "smtp.estudio.es"

    assert Tejente.EventBus.InMemory.published() |> inspect() |> String.contains?(@secret) ==
             false
  end

  test "ML5 the delivery hands the secret wrapped, only to the system actor" do
    deps = world()
    assert {:ok, :none} = load(deps)
    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    assert {:ok, {:ready, delivery}} = load(deps)
    refute inspect(delivery) =~ @secret
    assert delivery.secret.() == @secret
    assert {:error, {:forbidden, :system}} = LoadNetworkMail.run(input(%{}), deps)
  end

  test "ML5 a member, another admin, an agent key and the instance account read and change nothing" do
    deps = world()
    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    before = deps.mail_settings.get("estudio")
    test = fn _ -> send(self(), :tested) && :ok end

    for actor <- [
          Actor.user("u-luis", []),
          Actor.user("u-eva", []),
          Actor.agent("key-1", "u-ana", [], "estudio"),
          @instance
        ] do
      for {use_case, extra} <- [
            {GetNetworkMail, %{}},
            {SaveNetworkMail, Map.put(@resend, :test, test)},
            {RemoveNetworkMail, %{}}
          ] do
        assert {:error, {:forbidden, :network_admin}} = use_case.run(input(extra, actor), deps)
      end
    end

    refute_received :tested
    assert deps.mail_settings.get("estudio") == before
  end

  test "ML6 a failed test saves nothing and keeps what there was" do
    deps = world()
    fail = fn _ -> {:error, :credentials_refused} end

    assert {:error, {:test_failed, :credentials_refused}} =
             SaveNetworkMail.run(input(Map.put(@smtp, :test, fail)), deps)

    assert {:ok, nil} = get(deps)
    assert changes(deps) == []

    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    before = deps.mail_settings.get("estudio")
    assert {:error, _} = SaveNetworkMail.run(input(Map.put(@resend, :test, fail)), deps)
    assert deps.mail_settings.get("estudio") == before
  end

  test "ML6 an empty secret keeps the stored one; a new server, port or user asks for it again" do
    deps = world()
    assert :ok = SaveNetworkMail.run(input(ok()), deps)

    test = fn delivery -> send(self(), {:tested, delivery.secret.()}) && :ok end

    keep =
      @smtp |> Map.put(:secret, "") |> Map.put(:from, "otro@estudio.es") |> Map.put(:test, test)

    assert :ok = SaveNetworkMail.run(input(keep), deps)
    assert_received {:tested, @secret}

    for change <- [%{host: "smtp.otro.es"}, %{port: "465"}, %{username: "otro"}] do
      assert {:error, {:invalid, _, :secret_required}} =
               SaveNetworkMail.run(input(Map.merge(keep, change)), deps)
    end

    assert {:error, {:invalid, _, :secret_required}} =
             SaveNetworkMail.run(
               input(%{provider: "resend", from: "a@b.es", secret: "", test: test}),
               deps
             )

    refute_received {:tested, _}
  end

  test "ML5 what is not a configuration is refused" do
    deps = world()

    for {field, change} <- [
          provider: %{provider: "oauth"},
          from: %{from: "a\nb@c.es"},
          host: %{host: "smtp.estudio.es:25"},
          port: %{port: "veinte"},
          encryption: %{encryption: "none"},
          username: %{username: ""},
          secret_required: %{secret: ""}
        ] do
      assert {:error, {:invalid, _, ^field}} =
               SaveNetworkMail.run(input(ok(Map.merge(@smtp, change))), deps)
    end
  end

  test "ML5 a secret that cannot be read is a failure and is asked again" do
    deps = world()
    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    FakeMailCipher.change_key()

    assert {:ok, %{unreadable?: true, failure: "unreadable"}} = get(deps)
    assert {:ok, {:unreadable, _}} = load(deps)

    assert {:error, {:invalid, _, :secret_required}} =
             SaveNetworkMail.run(input(ok(Map.put(@smtp, :secret, ""))), deps)

    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    assert {:ok, %{unreadable?: false, failure: nil}} = get(deps)
  end

  test "ML7 a failure is kept until a mail goes out or it is saved again; an old one is ignored" do
    deps = world()
    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    {:ok, {:ready, %{revision: revision}}} = load(deps)

    record = fn result, revision ->
      RecordNetworkMailDelivery.run(
        %{actor: Actor.system(), network: "estudio", revision: revision, result: result},
        deps
      )
    end

    assert :ok = record.({:failed, :timeout}, revision)
    assert {:ok, %{failure: "timeout", failed_at: %DateTime{}}} = get(deps)
    assert :ok = record.(:ok, revision)
    assert {:ok, %{failure: nil}} = get(deps)

    assert :ok = record.({:failed, :timeout}, DateTime.add(revision, -1))
    assert {:ok, %{failure: nil}} = get(deps)

    assert {:error, {:forbidden, :system}} =
             RecordNetworkMailDelivery.run(input(%{revision: revision, result: :ok}), deps)
  end

  test "ML5 removing goes back to the instance, is logged, and removing nothing writes nothing" do
    deps = world()
    assert :ok = RemoveNetworkMail.run(input(%{}), deps)
    assert changes(deps) == []
    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    assert :ok = RemoveNetworkMail.run(input(%{}), deps)
    assert {:ok, nil} = get(deps)
    assert [%{detail: %{"mail" => "removed"}} | _] = changes(deps)
  end

  defp meanwhile(:deleted, deps),
    do: {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)

  defp meanwhile(:suspended, deps),
    do: {:ok, _} = SuspendNetwork.run(%{actor: @instance, id: "estudio"}, deps)

  defp meanwhile(:demoted, deps) do
    member = deps.memberships.search("u-ana", "estudio")
    :ok = deps.memberships.update(%{member | admin: false})
  end

  for {change, error} <- [
        deleted: {:network_deleted, "estudio"},
        suspended: {:network_suspended, "estudio"},
        demoted: {:forbidden, :network_admin}
      ] do
    test "ML5 TN10 the network or its admin #{change} during the test: nothing is kept" do
      deps = world()

      test = fn _ ->
        meanwhile(unquote(change), deps)
        :ok
      end

      assert {:error, unquote(Macro.escape(error))} =
               SaveNetworkMail.run(input(Map.put(@smtp, :test, test)), deps)

      assert deps.mail_settings.get("estudio") == nil
      assert changes(deps) == []
    end
  end

  test "ML5 a suspended network takes no writes, TN10 deleting it deletes the row, and it is not exported" do
    deps = world()
    assert :ok = SaveNetworkMail.run(input(ok()), deps)

    {:ok, export} = ExportNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    refute inspect(export) =~ "smtp.estudio.es"
    refute inspect(export) =~ @secret

    {:ok, _} = SuspendNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert {:error, {:network_suspended, "estudio"}} = SaveNetworkMail.run(input(ok()), deps)
    assert {:error, {:network_suspended, "estudio"}} = RemoveNetworkMail.run(input(%{}), deps)

    {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert deps.mail_settings.get("estudio") == nil
  end

  test "ML9 there is mail of a network when an active one has a mail that can be read" do
    deps = world()
    any = fn -> AnyNetworkMail.run(%{actor: Actor.system()}, deps) end
    assert {:ok, false} = any.()

    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    assert {:ok, true} = any.()

    of = &AnyNetworkMail.run(%{actor: Actor.system(), network: &1}, deps)
    assert {:ok, true} = of.("estudio")
    assert {:ok, false} = of.("taller")

    FakeMailCipher.change_key()
    assert {:ok, false} = any.()
  end

  test "ML9 the mail of a suspended network does not count, and only the system asks" do
    deps = world()
    assert :ok = SaveNetworkMail.run(input(ok()), deps)
    {:ok, _} = SuspendNetwork.run(%{actor: @instance, id: "estudio"}, deps)

    assert {:ok, false} = AnyNetworkMail.run(%{actor: Actor.system()}, deps)
    assert {:error, {:forbidden, :system}} = AnyNetworkMail.run(%{actor: ana()}, deps)
  end
end
