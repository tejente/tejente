defmodule TejenteWeb.NetworkImportRichTest do
  # A network with something in every collection that travels, made through the application, goes and comes back
  # (NI3, NI5; SPRINT-181): what a real network holds is never refused.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.ImportHelpers
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows
  alias Tejente.Networks.Networks.Application.ReadPackageRows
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
end
