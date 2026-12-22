defmodule TejenteWeb.ApiKeyProfilesTest do
  use ExUnit.Case, async: true

  # the words of these tests are Spanish: fix the language of the process (I18N3)
  setup do
    Gettext.put_locale(TejenteWeb.Gettext, "es")
    :ok
  end

  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Networks.Memberships.Application.Permissions, as: MemberPermissions
  alias Tejente.Networks.Settings.Application.Permissions, as: AreaPermissions
  alias TejenteWeb.ApiKeyProfiles

  @network [
    AreaPermissions.fetch!("networks.area.manage"),
    MemberPermissions.fetch!("networks.member.manage")
  ]

  @member_read MemberPermissions.fetch!("networks.member.read")
  # RP9: the role cards, picked one by one like the two above, and in no OAuth scope
  @roles ~w(networks.role.read networks.role.write)

  # Instance-only capabilities (ADR-048): they cross networks, so no network-scoped API key may
  # carry them and they are not implicit for every user. The network view's capability is implicit
  # but has no MCP tool, so it is not a preset either.
  # a person's own preference (MC19): implicit, and in no profile of a key
  @member_wake MemberPermissions.fetch!("networks.member.wake")
  @instance ~w(knowledge.ai_cost.read knowledge.ai_cost.manage)
  @implicit_only ~w(knowledge.ai_cost.read_network)
  # held by the administrator through its role (`:all`), never implicit and in no preset (EN10)
  @admin_only ~w(knowledge.entity.trust knowledge.skill.govern)
  @declared Permissions.permissions()

  test "the read profile is a subset of write; decide and audit are not presets" do
    read = ApiKeyProfiles.permissions("read", false)
    write = ApiKeyProfiles.permissions("write", false)

    assert read -- write == []
    assert "knowledge.claim.propose" in write
    refute "knowledge.claim.decide" in write
    refute "knowledge.claim.audit" in write
    refute "knowledge.claim.decide" in read

    assert "knowledge.claim.decide" in ApiKeyProfiles.permissions("write", true)
  end

  test "SS14 governing the network skill is in no preset and no implicit capability" do
    permission = "knowledge.skill.govern"

    refute permission in ApiKeyProfiles.permissions("write", true)
    refute permission in ApiKeyProfiles.for_scopes(["read", "write", "decide", "admin"])
    refute permission in Roles.implicit_permissions()
    assert permission in ApiKeyProfiles.all()
  end

  test "SS14 only the network skill is governed by a membership admin with no role, and never by full" do
    permission = "knowledge.skill.govern"

    assert Roles.network_admin_permissions() == [permission]
    refute permission in Roles.full_permissions([])
    assert permission in Roles.full_permissions(["admin"])
  end

  test "every profile permission is declared and implicit for users" do
    profiles = (@declared -- @instance) -- @implicit_only
    implicit = (@declared -- @instance) -- @admin_only

    assert Enum.sort(ApiKeyProfiles.all()) ==
             Enum.sort(profiles ++ @roles ++ [@member_read | @network])

    assert Enum.sort(Roles.implicit_permissions()) ==
             Enum.sort(implicit ++ @roles ++ [@member_read, @member_wake | @network])

    for profile <- ["read", "write"], permission <- ApiKeyProfiles.permissions(profile, false) do
      assert permission in Roles.known_permissions()
    end

    # Configuring the network is never a preset: it is picked one by one.
    for profile <- ["read", "write"], permission <- @network do
      refute permission in ApiKeyProfiles.permissions(profile, false)
    end

    for permission <- @roles do
      for profile <- ["read", "write"],
          do: refute(permission in ApiKeyProfiles.permissions(profile, false))

      refute permission in ApiKeyProfiles.for_scopes(["read", "write", "decide", "admin"])
    end

    assert Enum.sort(@network -- ApiKeyProfiles.all()) == []
  end

  test "AK1 the selector offers read, full and custom, in that order" do
    assert Enum.map(ApiKeyProfiles.options(), & &1.id) == ["read", "full", "custom"]
    assert ApiKeyProfiles.permissions("full", false) == []
    assert ApiKeyProfiles.available?("full", [])
  end

  test "AK1 label/2 knows read and full; the old write presets and anything else are custom" do
    read = ApiKeyProfiles.permissions("read", false)
    write = ApiKeyProfiles.permissions("write", false)
    decide = ApiKeyProfiles.permissions("write", true)

    assert ApiKeyProfiles.label(read) == :read
    assert ApiKeyProfiles.label([], true) == :full
    assert ApiKeyProfiles.label(write) == :custom
    assert ApiKeyProfiles.label(decide) == :custom
    assert ApiKeyProfiles.label(ApiKeyProfiles.all()) == :custom
    assert ApiKeyProfiles.label(["ops.outbox.manage"]) == :custom
  end

  test "AK1 the full scope is recognised and the old scopes keep their meaning" do
    assert ApiKeyProfiles.full_scope?(["read", "full", "net:acme"])
    refute ApiKeyProfiles.full_scope?(["read", "write", "decide", "admin"])
    assert ApiKeyProfiles.for_scopes(["full"]) == []

    assert ApiKeyProfiles.for_scopes(["read"]) ==
             Enum.sort(ApiKeyProfiles.permissions("read", false))

    assert "knowledge.claim.decide" in ApiKeyProfiles.for_scopes(["read", "write", "decide"])
  end

  test "the preview words follow the stored permissions" do
    assert "consultar áreas" in ApiKeyProfiles.words(ApiKeyProfiles.permissions("read", false))
    assert "proponer" in ApiKeyProfiles.words(ApiKeyProfiles.permissions("write", false))
    refute "decidir" in ApiKeyProfiles.words(ApiKeyProfiles.permissions("write", false))
    assert "decidir" in ApiKeyProfiles.words(ApiKeyProfiles.permissions("write", true))
  end

  test "available?/2 only offers what the user may delegate" do
    read = ApiKeyProfiles.permissions("read", false)
    write = ApiKeyProfiles.permissions("write", false)

    assert ApiKeyProfiles.available?("read", read)
    refute ApiKeyProfiles.available?("write", read)
    assert ApiKeyProfiles.available?("write", write)
    assert ApiKeyProfiles.available?("custom", [])
  end

  test "the custom groups keep only delegable permissions" do
    groups = ApiKeyProfiles.groups(ApiKeyProfiles.all())

    assert Enum.map(groups, &elem(&1, 0)) == [
             "Áreas",
             "Fichas",
             "Grafo",
             "Preguntas",
             "Documentos",
             "Handoffs",
             "Trabajo",
             "Flujos de trabajo",
             "Skills",
             "Entidades",
             "Punteros",
             "Secretos",
             "Peticiones de acceso",
             "Pendientes",
             "Miembros",
             "Red"
           ]

    read_groups = ApiKeyProfiles.groups(ApiKeyProfiles.permissions("read", false))

    assert Enum.map(read_groups, &elem(&1, 0)) == [
             "Áreas",
             "Fichas",
             "Documentos",
             "Handoffs",
             "Trabajo",
             "Flujos de trabajo",
             "Skills",
             "Entidades",
             "Punteros",
             "Peticiones de acceso",
             "Pendientes",
             "Miembros"
           ]
  end

  test "the network group carries the admin capabilities and their labels" do
    assert {"Red", @network ++ @roles} in ApiKeyProfiles.groups(ApiKeyProfiles.all())

    for permission <- @network ++ @roles do
      label = ApiKeyProfiles.permission_label(permission)
      assert String.downcase(label) in ApiKeyProfiles.words(ApiKeyProfiles.all())
      assert label != permission
    end
  end

  test "CN4 an OAuth connection is labelled by its scopes: full, read or custom" do
    assert ApiKeyProfiles.scopes_label(["full", "net:estudio"]) == :full
    assert ApiKeyProfiles.scopes_label(["read", "net:estudio"]) == :read
    assert ApiKeyProfiles.scopes_label(["read", "write", "net:estudio"]) == :custom
    assert ApiKeyProfiles.scopes_label(["read", "decide"]) == :custom
    assert ApiKeyProfiles.scopes_label(["net:estudio"]) == :custom
  end
end
