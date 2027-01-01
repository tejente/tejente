defmodule TejenteWeb.NetworkImportRichTest do
  # A network with something in every collection that travels, made through the application, goes and comes back
  # (NI3, NI5; SPRINT-181): what a real network holds is never refused.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.ImportHelpers
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows
  alias Tejente.Knowledge.Shared.Infrastructure.Codec

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    CreateInvitation,
    UpdateMember
  }

  alias Tejente.Networks.Networks.Application.{ReadPackageRows, SuspendNetwork}
  alias Tejente.Networks.Settings.Application.RenameNetwork
  alias Tejente.Shared.Actor
  alias TejenteWeb.NetworkImports
  alias TejenteWeb.Test.{AuthHelpers, RichWorld}

  setup_all do
    real_connections()
    exports!("rich")
    use_disk_vault()
    server = start_server()
    world = RichWorld.build(server.port)
    %{world: world, package: package_of(world.network, world.admin)}
  end

  # what no network can have in it, and why
  @cannot_be_filled []

  test "NI5 every collection that travels has something in the rich network", %{package: package} do
    package = opened!(package)
    names = EctoPackageRows.collections() ++ ReadPackageRows.collections()
    assert Enum.filter(names, &(lines(package, &1) == [])) == @cannot_be_filled
  end

  test "NI3 the rich network has gaps closed by a pointer and by a claim since purged", %{
    package: package
  } do
    package = opened!(package)
    claims = MapSet.new(lines(package, "knowledge.claims"), & &1["id"])
    proposals = for g <- lines(package, "knowledge.gaps"), g["proposal"], do: g["proposal"]
    assert Enum.any?(proposals, &String.starts_with?(&1, "pointer_"))

    assert Enum.any?(
             proposals,
             &(String.starts_with?(&1, "claim_") and not MapSet.member?(claims, &1))
           )
  end

  test "NI5 a network with something of every kind is imported and exports the same",
       %{world: world, package: package} do
    instance = AuthHelpers.create_user(["instance_admin"])
    copy = unique("rich-copy")
    job = queued(instance.actor, package, copy)
    run()
    job = job!(instance.actor, job)
    assert {job.state, job.failure, job.detail} == {:done, nil, nil}

    again = AuthHelpers.create_user()
    add_member(copy, again, "copy-admin", [], true)
    original = opened!(package)
    exported = opened!(package_of(copy, again))
    assert differences(original, world.network, exported, copy, "copy-admin") == []
  end

  defp imported!(instance, package, copy, email) do
    job = upload(instance.actor, package)
    {:ok, job} = NetworkImports.submit(instance.actor, job.id, %{email: email, network_id: copy})
    run()
    job = job!(instance.actor, job)
    assert {job.state, job.failure, job.detail} == {:done, nil, nil}
    job
  end

  defp joins!(job, user) do
    instance = AuthHelpers.create_user(["instance_admin"])
    {:ok, %{link: link}} = NetworkImports.invite_administrator(instance.actor, job.id)
    "/invitations/" <> token = URI.parse(link).path

    assert {:ok, %{actor_id: actor_id}} =
             AcceptInvitation.run(%{token: token, user_id: user.id, email: user.email})

    actor_id
  end

  defp members_of(package),
    do: package |> lines("networks.memberships") |> Map.new(&{&1["actor_id"], &1})

  test "NI11 an imported network that is used goes out and comes back again",
       %{world: world, package: package} do
    instance = AuthHelpers.create_user(["instance_admin"])
    admin = AuthHelpers.create_user()
    copy = unique("cycle")
    job = imported!(instance, package, copy, admin.email)
    me = joins!(job, admin)
    %{actor: actor} = admin

    first = members_of(opened!(package))
    waiting = first["odonnell"]
    assert waiting["email"] == world.apostrophe

    rename = %{actor: actor, network: copy, name: "Estudio Muñoz, otra vez"}
    assert {:ok, _} = RenameNetwork.run(rename)
    change = %{actor: actor, network: copy, actor_id: me, add_roles: []}
    assert {:error, :name_taken} = UpdateMember.run(Map.put(change, :name, "odonnell"))
    assert {:ok, _} = UpdateMember.run(Map.put(change, :name, "Ana Muñoz"))

    invite = %{actor: actor, network: copy, kind: :person, roles: [], admin: false}
    theirs = Map.merge(invite, %{email: world.apostrophe, actor_id: "someone-else"})
    assert {:error, {:awaiting_member, "odonnell"}} = CreateInvitation.run(theirs)

    new = AuthHelpers.create_user()

    assert {:ok, %{token: token}} =
             CreateInvitation.run(Map.merge(invite, %{email: new.email, actor_id: "nueva"}))

    assert {:ok, _} =
             AcceptInvitation.run(%{token: token, user_id: new.id, email: new.email})

    again = unique("cycle-again")
    next = package_of(copy, admin)
    imported!(instance, next, again, AuthHelpers.create_user().email)

    assert [%{"name" => "Estudio Muñoz, otra vez"}] =
             lines(opened!(next), "networks.networks")

    after_use = members_of(opened!(next))
    assert after_use["odonnell"]["waiting"]
    assert after_use["odonnell"]["email"] == world.apostrophe
    refute after_use[me]["waiting"]
    assert after_use[me]["name"] == "Ana Muñoz"
    assert Map.keys(first) -- Map.keys(after_use) == []
  end

  # a network of before NI11, as no writer leaves one now
  test "NI11 who joined and who waits under one e-mail and name are imported, and both ids stay",
       %{package: package} do
    instance = AuthHelpers.create_user(["instance_admin"])
    admin = AuthHelpers.create_user()
    copy = unique("twice")
    job = imported!(instance, package, copy, admin.email)
    me = joins!(job, admin)

    rows(
      "UPDATE networks.awaiting_members SET email = $2, name = 'Repetida' " <>
        "WHERE network_id = $1 AND actor_id = 'odonnell'",
      [copy, admin.email]
    )

    rows(
      "UPDATE networks.memberships SET name = 'repetida' WHERE network_id = $1 AND actor_id = $2",
      [copy, me]
    )

    next = package_of(copy, admin)
    again = unique("twice-again")
    other = AuthHelpers.create_user()
    imported!(instance, next, again, other.email)

    assert rows(
             "SELECT name, email FROM networks.awaiting_members " <>
               "WHERE network_id = $1 AND actor_id = 'odonnell'",
             [again]
           ) == [[nil, nil]]

    assert rows(
             "SELECT name, email FROM networks.awaiting_members " <>
               "WHERE network_id = $1 AND actor_id = $2",
             [again, me]
           ) == [["repetida", admin.email]]
  end

  test "NI3 a yes or no nobody answered in a package is written as no", %{package: package} do
    instance = AuthHelpers.create_user(["instance_admin"])
    copy = unique("nil-bool")

    unanswered =
      tampered(package, fn
        "knowledge.workflow_versions", lines -> Enum.map(lines, &unanswered/1)
        _, lines -> lines
      end)

    imported!(instance, unanswered, copy, AuthHelpers.create_user().email)

    stored =
      rows("SELECT data FROM knowledge.workflow_versions WHERE network_id = $1", [copy])
      |> Enum.flat_map(fn [data] -> Codec.decode(data).phases end)

    assert stored != []
    assert Enum.all?(stored, &(&1.requires_approval == false))
  end

  defp unanswered(%{"data" => data} = line) do
    version = Codec.decode(data)
    phases = Enum.map(version.phases, &%{&1 | requires_approval: nil})
    %{line | "data" => Codec.encode(%{version | phases: phases})}
  end

  test "NI5 a suspended network is exported and arrives active" do
    instance = AuthHelpers.create_user(["instance_admin"])
    source = create_network(unique("sus"))
    admin = AuthHelpers.create_user()
    add_member(source, admin, "boss", ["role:partner"], true)

    {:ok, _} =
      SuspendNetwork.run(%{
        actor: Actor.user("root", ["networks.network.suspend"]),
        id: source
      })

    copy = unique("sus-copy")
    imported!(instance, package_of(source, admin), copy, AuthHelpers.create_user().email)

    assert rows("SELECT status FROM networks.networks WHERE id = $1", [copy]) == [["active"]]

    assert rows("SELECT status FROM knowledge.network_status WHERE network_id = $1", [copy]) ==
             [["active"]]
  end
end
