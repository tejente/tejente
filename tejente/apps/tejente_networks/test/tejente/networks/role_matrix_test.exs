defmodule Tejente.Networks.RoleMatrixTest do
  # RP1-RP4, RP8: the role card, the matrix by area and the birth templates.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AddMember,
    CreateInvitation,
    ResendInvitation,
    UpdateMember
  }

  alias Tejente.Networks.Networks.Application.{CreateNetwork, LoadNetworkConfig}

  alias Tejente.Networks.Roles.Application.{
    ArchiveRole,
    CreateRole,
    DeleteRole,
    GetRole,
    ListRoles,
    UpdateRole
  }

  alias Tejente.Networks.Roles.Domain.{Matrix, Role, Templates}
  alias Tejente.Networks.Settings.Application.{CreateArea, UpdateArea}
  alias Tejente.Networks.Test.{Deps, FixedClock}
  alias Tejente.NetworksContracts.{RoleArchived, RoleCreated, RoleMatrixChanged, RoleUpdated}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @perms ~w(networks.role.manage networks.role.read networks.role.write)
  @ana Actor.user("u-ana", @perms)
  @luis Actor.user("u-luis", @perms)

  @areas [
    %{"id" => "projects", "owner" => "role:boss"},
    %{
      "id" => "legal",
      "owner" => "role:boss",
      "steward" => "role:qa",
      "policy" => %{"defaultVisibility" => "role:lawyer"}
    },
    %{"id" => "contracts", "parent" => "legal", "owner" => "role:boss"},
    %{"id" => "web", "owner" => "role:boss", "policy" => %{"defaultVisibility" => "public"}}
  ]

  defp world do
    deps = Deps.networks()

    {:ok, _} =
      CreateNetwork.run(
        %{actor: @instance, id: "estudio", name: "Estudio", settings: %{areas: @areas}},
        deps
      )

    for {user, actor, admin} <- [{"u-ana", "ana", true}, {"u-luis", "luis", false}] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: "estudio",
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

  defp base(extra), do: Map.merge(%{actor: @ana, network: "estudio"}, extra)

  defp card(deps, id) do
    {:ok, page} = GetRole.run(base(%{role_id: id}), deps)
    page
  end

  defp levels(deps, id),
    do: for(e <- card(deps, id).matrix, e.level, into: %{}, do: {e.area, e.level})

  test "RP1 the card has state and template, and the id never changes" do
    deps = world()
    {:ok, %{id: id}} = CreateRole.run(base(%{name: "Auditor", template: "reader"}), deps)

    assert %{card: %{state: :active, template: "reader", archived_at: nil}} = card(deps, id)

    {:ok, %{id: ^id}} = UpdateRole.run(base(%{role_id: id, name: "Inspector"}), deps)
    assert card(deps, id).role.id == "role:auditor"

    assert {:error, {:invalid, Role, :template}} =
             CreateRole.run(base(%{name: "Otro", template: "boss"}), deps)
  end

  test "RP2 levels are cumulative and without a cell there is no access" do
    for {level, i} <- Enum.with_index(Matrix.levels()),
        {asked, j} <- Enum.with_index(Matrix.levels()) do
      assert Matrix.includes?(level, asked) == j <= i
    end

    refute Matrix.includes?(nil, "read")

    deps = world()

    {:ok, %{id: id}} =
      CreateRole.run(base(%{name: "Auditor", matrix: [%{area: "legal", level: "decide"}]}), deps)

    # `contracts`, a sub-area of `legal`, inherits it (RP13)
    assert levels(deps, id) == %{"legal" => "decide", "contracts" => "decide"}
    assert Enum.map(card(deps, id).matrix, & &1.area) == ~w(projects legal contracts web)
  end

  test "RP2 a matrix with an unknown area, a bad level or a repeated cell writes nothing" do
    deps = world()

    for {matrix, reason} <- [
          {[%{area: "ghost", level: "read"}], {:unknown_area, ["ghost"]}},
          {[%{area: "web", level: "admin"}], {:invalid_level, "web"}},
          {[%{area: "web", level: "read"}, %{area: "web", level: "write"}],
           {:duplicate_entry, "web"}}
        ] do
      assert {:error, {:invalid_matrix, ^reason}} =
               CreateRole.run(base(%{name: "Auditor", matrix: matrix}), deps)
    end

    assert deps.roles.get("estudio", "role:auditor") == nil
  end

  test "RP2 what the area or the template grants cannot be lowered or removed through the role" do
    deps = world()

    assert {:error, {:invalid_matrix, {:granted, "projects", "owner", :area}}} =
             UpdateRole.run(base(%{role_id: "role:boss", unset: [%{area: "projects"}]}), deps)

    assert {:error, {:invalid_matrix, {:granted, "legal", "owner", :template}}} =
             UpdateRole.run(
               base(%{role_id: "role:admin", set: [%{area: "legal", level: "read"}]}),
               deps
             )
  end

  test "RP2 the area grants: its owner, and the role that is its audience, inherited by sub-areas" do
    deps = world()
    assert levels(deps, "role:boss") |> Map.values() |> Enum.uniq() == ["owner"]

    {:ok, %{id: "role:lawyer"}} = CreateRole.run(base(%{name: "Lawyer"}), deps)
    assert levels(deps, "role:lawyer") == %{"legal" => "read", "contracts" => "read"}
    # the steward gives no cell: it never read or decided by being steward
    assert card(deps, "role:qa").matrix |> Enum.reject(&is_nil(&1.level)) == []
  end

  test "RP3 visibility is derived from the area until it is set, and can be unset" do
    deps = world()
    {:ok, %{id: id}} = CreateRole.run(base(%{name: "Auditor"}), deps)

    seen = fn ->
      Map.new(card(deps, id).matrix, &{&1.area, {&1.visibility, &1.every_person_reads}})
    end

    assert seen.() == %{
             "projects" => {"invisible", true},
             "legal" => {"invisible", false},
             "contracts" => {"invisible", false},
             "web" => {"open", true}
           }

    {:ok, _} =
      UpdateRole.run(
        base(%{
          role_id: id,
          set: [
            %{area: "projects", visibility: "discoverable"},
            %{area: "legal", visibility: "open"}
          ]
        }),
        deps
      )

    assert %{"projects" => {"discoverable", false}, "legal" => {"open", true}} = seen.()

    {:ok, _} =
      UpdateRole.run(
        base(%{role_id: id, unset: [%{area: "projects", what: "visibility"}]}),
        deps
      )

    assert %{"projects" => {"invisible", true}} = seen.()
  end

  test "RP3 changing the audience of an area drops the visibility set on it and on who inherits it" do
    deps = world()

    {:ok, _} =
      UpdateRole.run(
        base(%{
          role_id: "role:qa",
          set: for(a <- ~w(legal contracts web), do: %{area: a, visibility: "open"})
        }),
        deps
      )

    update = fn area, changes ->
      {:ok, _} =
        UpdateArea.run(
          %{actor: @ana, network: "estudio", area_id: area, changes: changes},
          deps
        )

      deps.roles.visibility("estudio") |> Map.keys() |> Enum.sort()
    end

    # nothing about who reads changes
    assert update.("web", %{"description" => "Public pages"}) == ~w(contracts legal web)
    assert update.("legal", %{"policy" => %{"defaultVisibility" => "role:qa"}}) == ["web"]
  end

  test "RP4 a new network has the four template roles, as data" do
    deps = world()
    {:ok, list} = ListRoles.run(base(%{}), deps)

    assert Enum.sort(for r <- list, r.template, do: r.template) == Enum.sort(Templates.names())
    assert levels(deps, "role:admin") |> Map.values() == List.duplicate("owner", 4)
    # internal areas only: not the restricted ones nor the public one
    assert levels(deps, "role:member") == %{"projects" => "write"}
    assert levels(deps, "role:reader") == %{"projects" => "read"}
    assert levels(deps, "role:external-collaborator") == %{}
  end

  test "RP4 the admin template covers the areas created later" do
    deps = world()

    {:ok, _} =
      CreateArea.run(
        %{actor: @ana, network: "estudio", area: %{"id" => "new", "owner" => "role:boss"}},
        deps
      )

    assert levels(deps, "role:admin")["new"] == "owner"
    assert levels(deps, "role:reader")["new"] == "read"
  end

  test "RP4 the matrix given at creation replaces the cells of a template for internal areas" do
    deps = world()

    {:ok, %{id: id}} =
      CreateRole.run(
        base(%{name: "Auditor", template: "reader", matrix: [%{area: "legal", level: "read"}]}),
        deps
      )

    assert levels(deps, id) == %{"legal" => "read", "contracts" => "read"}
  end

  # the roles of the world, telling each time their list is read
  defmodule CountedRoles do
    def use(roles), do: Process.put(__MODULE__, roles)

    def list(network) do
      send(self(), :roles_read)
      Process.get(__MODULE__).list(network)
    end

    def cells(network), do: Process.get(__MODULE__).cells(network)
    def visibility(network), do: Process.get(__MODULE__).visibility(network)
  end

  test "PF14 the configuration reads the roles of the network once" do
    deps = world()
    CountedRoles.use(deps.roles)

    {:ok, %{roles: roles, matrix: %{"cells" => cells}}} =
      LoadNetworkConfig.run("estudio", %{deps | roles: CountedRoles})

    assert roles != [] and cells != []
    assert_received :roles_read
    refute_received :roles_read
  end

  test "RP6 the configuration carries the cells and the visibility set, not what the areas say" do
    deps = world()

    {:ok, _} =
      CreateRole.run(base(%{name: "Auditor", matrix: [%{area: "legal", level: "read"}]}), deps)

    {:ok, %{matrix: %{"cells" => cells, "visibility" => %{}}}} =
      LoadNetworkConfig.run("estudio", deps)

    mine = Enum.filter(cells, &(&1["role"] == "role:auditor"))

    assert mine == [
             %{"role" => "role:auditor", "area" => "legal", "level" => "read"},
             %{"role" => "role:auditor", "area" => "contracts", "level" => "read"}
           ]

    refute Enum.any?(cells, &(&1["role"] == "role:boss"))
  end

  # A sub-area only restricts its parent. Areas of the tree, apart from the ones of the world.
  @tree [
    %{"id" => "sales", "owner" => "role:boss", "policy" => %{"defaultVisibility" => "public"}},
    %{"id" => "offers", "parent" => "sales", "owner" => "role:boss"},
    %{"id" => "deals", "parent" => "offers", "owner" => "role:boss"},
    %{
      "id" => "payroll",
      "parent" => "sales",
      "owner" => "role:hr",
      "policy" => %{"defaultVisibility" => "role:hr"}
    }
  ]

  defp role(scope \\ nil, level \\ nil),
    do: %Role{
      network_id: "n",
      id: "role:auditor",
      name: "Auditor",
      area_scope: scope,
      area_level: level
    }

  defp row(role, cells, visibility \\ %{}) do
    cells = Map.new(cells, fn {area, level} -> {{role.id, area}, level} end)

    @tree
    |> Matrix.of_role(role, cells, visibility)
    |> Map.new(&{&1.area, &1.level})
  end

  describe "RP13 a sub-area inherits and only restricts" do
    test "RP13 without a cell of its own it has the parent's level, at any depth" do
      assert %{"sales" => "write", "offers" => "write", "deals" => "write"} =
               row(role(), %{"sales" => "write"})
    end

    test "RP13 a lower cell of its own wins, and is what its sub-areas inherit" do
      assert %{"sales" => "write", "offers" => "read", "deals" => "read"} =
               row(role(), %{"sales" => "write", "offers" => "read"})
    end

    test "RP13 a stored cell above the parent counts as the parent's, also when the parent goes down" do
      assert %{"offers" => "propose", "deals" => "propose"} =
               row(role(), %{"sales" => "propose", "offers" => "decide", "deals" => "owner"})
    end

    test "RP13 a cell without any in a parent nobody else reads gives nothing" do
      areas = [
        %{
          "id" => "legal",
          "owner" => "role:boss",
          "policy" => %{"defaultVisibility" => "role:x"}
        },
        %{"id" => "contracts", "parent" => "legal", "owner" => "role:boss"}
      ]

      cells = %{{"role:auditor", "contracts"} => "write"}

      assert [%{level: nil}, %{level: nil}] = Matrix.of_role(areas, role(), cells, %{})
      assert Matrix.role_cells(areas, [role()], cells, %{}) == []
    end

    test "RP13 a sub-area that closes itself (narrower audience or restricted) inherits nothing" do
      assert %{"payroll" => nil} = row(role(), %{"sales" => "write"})

      assert %{"offers" => nil, "deals" => nil} =
               row(role(), %{"sales" => "write"}, %{"offers" => "invisible"})

      # what it names itself is its own, capped by the parent
      assert %{"offers" => "read"} =
               row(role(), %{"sales" => "write", "offers" => "read"}, %{"offers" => "invisible"})
    end

    test "RP13 the owner of the parent is not inherited, and what the sub-area names is not capped" do
      boss = %{role() | id: "role:hr"}
      assert %{"sales" => nil, "payroll" => "owner"} = row(boss, %{})
    end

    test "RP14 a restricted parent restricts its sub-areas; a sub-area is never more open" do
      assert Matrix.restricted(@tree, %{"sales" => "discoverable", "offers" => "open"}) ==
               %{
                 "sales" => "discoverable",
                 "offers" => "discoverable",
                 "deals" => "discoverable",
                 "payroll" => "discoverable"
               }

      assert Matrix.restricted(@tree, %{"sales" => "discoverable", "offers" => "invisible"})[
               "deals"
             ] == "invisible"

      # an `open` under a parent that is not open is dropped
      assert Matrix.restricted(@tree, %{"payroll" => "open", "offers" => "open"}) ==
               %{"offers" => "open", "payroll" => "open"}

      closed = [
        %{"id" => "a", "owner" => "role:boss"},
        %{"id" => "b", "parent" => "a", "owner" => "role:boss"}
      ]

      assert Matrix.restricted(closed, %{"b" => "open"}) == %{}
    end

    test "RP14 restricting a parent leaves no sub-area above, template roles included" do
      reader = role(:internal, "read")

      areas = [
        %{"id" => "ops", "owner" => "role:boss"},
        %{"id" => "it", "parent" => "ops", "owner" => "role:boss"}
      ]

      assert [%{level: "read"}, %{level: "read"}] = Matrix.of_role(areas, reader, %{}, %{})

      assert [%{level: nil}, %{level: nil}] =
               Matrix.of_role(areas, reader, %{}, %{"ops" => "invisible"})
    end

    test "RP14 changes refuse a level above the parent and a visibility more open, naming the parent" do
      set = fn entries ->
        Matrix.changes(@tree, role(), %{}, %{}, entries, [])
      end

      assert {:error, {:invalid_matrix, {:above_parent, "offers", "sales", "read"}}} =
               set.([%{area: "offers", level: "write"}])

      # raising the parent in the same call is fine
      assert {:ok, _} =
               set.([%{area: "sales", level: "write"}, %{area: "offers", level: "write"}])

      assert {:error,
              {:invalid_matrix, {:visibility_above_parent, "offers", "sales", "invisible"}}} =
               Matrix.changes(
                 @tree,
                 role(),
                 %{},
                 %{"sales" => "invisible"},
                 [%{area: "offers", visibility: "discoverable"}],
                 []
               )

      assert {:ok, _} = set.([%{area: "offers", visibility: "invisible"}])
    end
  end

  describe "RP8 archiving" do
    test "RP8 an expired invitation with an archived role is neither resent nor accepted" do
      deps = world()
      {:ok, %{id: id}} = CreateRole.run(base(%{name: "Temp"}), deps)

      {:ok, %{invitation: invitation, token: token}} =
        CreateInvitation.run(
          %{
            actor: @ana,
            network: "estudio",
            email: "n@example.com",
            actor_id: "nuria",
            kind: :person,
            roles: [id]
          },
          deps
        )

      FixedClock.advance_days(8)
      {:ok, _} = ArchiveRole.run(base(%{role_id: id, reason: "over"}), deps)

      assert {:error, {:role_archived, [^id]}} =
               ResendInvitation.run(base(%{id: invitation.id}), deps)

      # even with the invitation open again, it gives nothing
      FixedClock.advance_days(-8)

      assert {:error, :invalid_invitation} =
               AcceptInvitation.run(%{user_id: "u-nuria", token: token}, deps)

      assert deps.memberships.search("u-nuria", "estudio") == nil
    end

    test "RP8 a role with people, areas or open invitations is not archived, and says which" do
      deps = world()

      {:ok, _} =
        UpdateMember.run(
          %{actor: @ana, network: "estudio", actor_id: "luis", add_roles: ["role:qa"]},
          deps
        )

      {:ok, _} =
        CreateInvitation.run(
          %{
            actor: @ana,
            network: "estudio",
            email: "n@example.com",
            actor_id: "nuria",
            kind: :person,
            roles: ["role:qa"]
          },
          deps
        )

      assert {:error,
              {:role_in_use, %{members: ["luis"], areas: ["legal"], invitations: ["nuria"]}}} =
               ArchiveRole.run(base(%{role_id: "role:qa", reason: "gone"}), deps)

      assert {:error, {:role_in_use, %{areas: areas}}} =
               ArchiveRole.run(base(%{role_id: "role:boss", reason: "gone"}), deps)

      assert length(areas) == 4
    end

    test "RP8 an archived role stays readable and cannot be granted or changed" do
      deps = world()

      {:ok, %{id: id}} =
        CreateRole.run(base(%{name: "Temp", matrix: [%{area: "legal", level: "read"}]}), deps)

      assert {:error, {:invalid, Role, :reason}} = ArchiveRole.run(base(%{role_id: id}), deps)
      assert {:ok, _} = ArchiveRole.run(base(%{role_id: id, reason: "project over"}), deps)
      assert {:ok, _} = ArchiveRole.run(base(%{role_id: id, reason: "again"}), deps)

      assert %{card: %{state: :archived, archived_at: %DateTime{}}, history: [last | _]} =
               card(deps, id)

      assert %{action: "archived", reason: "project over", actor_id: "ana"} = last

      assert {:error, {:role_archived, [^id]}} =
               UpdateMember.run(
                 %{actor: @ana, network: "estudio", actor_id: "luis", add_roles: [id]},
                 deps
               )

      assert {:error, {:role_archived, [^id]}} =
               CreateArea.run(
                 %{actor: @ana, network: "estudio", area: %{"id" => "z", "owner" => id}},
                 deps
               )

      assert {:error, {:role_archived, [^id]}} =
               UpdateRole.run(base(%{role_id: id, name: "Other"}), deps)

      {:ok, %{matrix: %{"cells" => cells}}} = LoadNetworkConfig.run("estudio", deps)
      refute Enum.any?(cells, &(&1["role"] == id))

      assert :ok = DeleteRole.run(base(%{role_id: id}), deps)
      assert deps.roles.cells("estudio") == %{}
    end
  end

  test "RP9 only the admin writes, and the write permission is needed to archive" do
    deps = world()

    for result <- [
          CreateRole.run(%{actor: @luis, network: "estudio", name: "X"}, deps),
          UpdateRole.run(%{actor: @luis, network: "estudio", role_id: "role:qa"}, deps),
          ArchiveRole.run(
            %{actor: @luis, network: "estudio", role_id: "role:qa", reason: "x"},
            deps
          )
        ] do
      assert {:error, {:forbidden, :network_admin}} = result
    end

    reader = Actor.user("u-ana", ~w(networks.role.read))

    assert {:error, {:forbidden, "networks.role.write"}} =
             ArchiveRole.run(
               %{actor: reader, network: "estudio", role_id: "role:qa", reason: "x"},
               deps
             )
  end

  test "RP10 history says who did what and why; a repeated request writes once" do
    deps = world()

    create = base(%{name: "Temp", request_id: "r1", reason: "for the audit"})
    {:ok, %{id: id}} = CreateRole.run(create, deps)
    assert {:ok, %{id: ^id}} = CreateRole.run(create, deps)

    update = base(%{role_id: id, set: [%{area: "legal", level: "read"}], request_id: "r2"})
    {:ok, _} = UpdateRole.run(update, deps)
    {:ok, _} = UpdateRole.run(update, deps)

    assert {:error, :duplicate_request} =
             UpdateRole.run(%{update | role_id: "role:qa"}, deps)

    assert [
             %{action: "matrix_changed", actor_id: "ana"},
             %{action: "created", reason: "for the audit"}
           ] = card(deps, id).history

    assert [
             %RoleCreated{role_id: ^id},
             %RoleMatrixChanged{role_id: ^id}
           ] = Enum.filter(deps.event_bus.published(), &match?(%{role_id: ^id}, &1))

    refute Enum.any?(deps.event_bus.published(), &match?(%RoleUpdated{}, &1))
    refute Enum.any?(deps.event_bus.published(), &match?(%RoleArchived{}, &1))
  end
end
