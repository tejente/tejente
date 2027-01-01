defmodule TejenteWeb.Test.RichWorld do
  @moduledoc """
  The network of the no-leak battery, named and written in Spanish, with, besides, what leaves something in every collection that travels in a
  package, made through the tools and use cases of the application, never as rows: a gap closed by a claim, one
  by a pointer, one of the health of a pointer repaired, a purged entity, a removed member with works and
  history, a deleted role, a changed area visibility, a member whose e-mail has an apostrophe and a confirmed
  external system (NI5, SPRINT-181).
  """
  import ExUnit.Assertions
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.Users.Application.RegisterUser
  alias Tejente.Knowledge.ExternalSystems.Application.{ConfirmPin, Register}
  alias Tejente.Knowledge.Ingest.Application.RunImports
  alias Tejente.Knowledge.Pointers.Application.Health
  alias Tejente.Networks.Memberships.Application.RemoveMember
  alias Tejente.Networks.Roles.Application.DeleteRole
  alias Tejente.Networks.Settings.Application.{RenameNetwork, UpdateAreaVisibility}
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.{AuthHelpers, NoLeakWorld, RecordingSender}

  @areas ~w(publica comercial finanzas direccion)

  @doc "Returns the world of `NoLeakWorld` with `:admin`, a network admin who can export it."
  def build(port) do
    world =
      NoLeakWorld.build(port,
        areas: @areas,
        content: %{pub: :full, fin: :full, dir: :claim, res: :claim},
        links: [{:pub, :fin}],
        waits: [:fin]
      )

    admin = AuthHelpers.create_user()
    add_member(world.network, admin, "auditor", ["role:boss"], true)
    w = Map.put(world, :admin, admin)

    :ok = gap_closed_by_claim(w)
    :ok = gap_closed_by_pointer(w)
    :ok = health_gap_repaired(w)
    :ok = corrected_proposal(w)
    :ok = purged_entity(w)
    :ok = ingested(w)
    :ok = declined_onboarding(w)
    :ok = removed_member(w)
    :ok = roles(w)
    :ok = area_visibility(w)
    :ok = asked_for_access(w)
    :ok = external_system(w)
    :ok = in_spanish(w)
    w |> Map.put(:apostrophe, apostrophe_member(w))
  end

  defp req, do: unique("rich")

  defp boss(w, tool, args), do: NoLeakWorld.ok(NoLeakWorld.as(w, "boss", tool, args))
  defp asker(w, tool, args), do: NoLeakWorld.ok(NoLeakWorld.as(w, "asker", tool, args))

  defp decide(w, ids, more),
    do: boss(w, "decide", Map.merge(%{"requestId" => req(), "ids" => List.wrap(ids)}, more))

  defp gap(w, question) do
    args = %{"requestId" => req(), "question" => question, "suggestedArea" => "publica"}
    asker(w, "report_gap", args)["gapId"]
  end

  defp claim(w, text, more), do: NoLeakWorld.publish(w, "publica", text, more)

  # the proposal of the gap stays in it, closed
  defp gap_closed_by_claim(w) do
    gap = gap(w, "Which door do couriers use on Sundays?")
    claim(w, "Couriers use the north door on Sundays.", %{"resolvesGap" => gap})
    :ok
  end

  defp entity(w, name) do
    boss(w, "entity", %{
      "action" => "types",
      "op" => "declare",
      "requestId" => req(),
      "area" => "publica",
      "name" => "#{name}kind",
      "kind" => "generic"
    })

    boss(w, "entity", %{
      "action" => "create",
      "requestId" => req(),
      "area" => "publica",
      "type" => "#{name}kind",
      "name" => name,
      "responsible" => "boss"
    })["entityId"]
  end

  defp pointer(w, name) do
    id =
      boss(w, "pointer", %{
        "action" => "create",
        "requestId" => req(),
        "area" => "publica",
        "name" => name,
        "description" => "Where #{name} lives.",
        "destination" => entity(w, "#{name} sheet"),
        "procedure" => "Open the sheet of #{name}."
      })["pointerId"]

    decide(w, id, %{"action" => "approve"})
    id
  end

  # the proposal of the gap is a pointer
  defp gap_closed_by_pointer(w) do
    pointer = pointer(w, "Stockroom")
    gap = gap(w, "How many pallets are in the stockroom today?")
    more = %{"action" => "close_gap", "closeReason" => "live_data", "pointer" => pointer}
    decide(w, gap, more)
    :ok
  end

  # a pointer that breaks opens a gap, and repairing it closes it with the pointer as its proposal
  defp health_gap_repaired(w) do
    pointer = pointer(w, "Timetable")
    verify = %{"action" => "verify", "requestId" => req(), "id" => pointer}
    boss(w, "pointer", Map.merge(verify, %{"outcome" => "broken", "reason" => "Moved."}))
    d = Composition.scheduled_deps(w.network)
    _ = Health.run(%{d | config: %{d.config | pointer_unanswered_days: 0}})

    gaps = Composition.scheduled_deps(w.network)
    assert Enum.any?(gaps.gaps.list(gaps.scope, %{}), &(&1.question =~ pointer))

    boss(w, "pointer", Map.merge(verify, %{"requestId" => req(), "outcome" => "ok"}))
    :ok
  end

  # a proposal an agent made and the owner rejects is kept as an example of its area
  defp corrected_proposal(w) do
    text = "The canteen opens at seven."

    boss(w, "manage_areas", %{
      "action" => "create",
      "id" => "cantina",
      "owner" => "role:boss",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => "public"}
    })

    proposed =
      asker(w, "propose", %{
        "requestId" => req(),
        "type" => "new",
        "area" => "cantina",
        "text" => text,
        "source" => %{"location" => "drive://canteen", "excerpt" => text}
      })

    if is_nil(proposed["claimId"]), do: flunk(inspect(proposed))

    decide(w, proposed["claimId"], %{"action" => "reject", "reason" => "It opens at eight."})
    :ok
  end

  # deleting it leaves its tombstone, and purges what hung only on it
  defp purged_entity(w) do
    entity = entity(w, "Former supplier")
    # the gap it answered stays closed, naming a claim that will not exist
    gap = gap(w, "How is the former supplier paid?")
    claim = claim(w, "The former supplier is paid by cheque.", %{"resolvesGap" => gap})

    boss(w, "entity", %{
      "action" => "link",
      "requestId" => req(),
      "id" => entity,
      "target" => claim
    })

    boss(w, "entity", %{
      "action" => "delete",
      "requestId" => req(),
      "id" => entity,
      "reason" => "Asked to be forgotten."
    })

    :ok
  end

  # what an import of documents proposes in a reviewed area, rejected: an example of its area
  defp ingested(w) do
    proposed =
      boss(w, "ingest", %{
        "requestId" => req(),
        "area" => "cantina",
        "mode" => "pre_extracted",
        "source" => %{"location" => "drive://manual"},
        "claims" => [
          %{
            "text" => "Badges are returned at the desk.",
            "excerpt" => "Return badges.",
            "excerptFingerprint" =>
              "sha256:" <> Base.encode16(:crypto.hash(:sha256, "Return badges."), case: :lower)
          }
        ]
      })

    %{"jobId" => job} = proposed
    {:ok, %{finished: [^job]}} = RunImports.run(Composition.scheduled_deps(w.network))
    d = Composition.scheduled_deps(w.network)

    [claim | _] =
      for c <- d.claims.get_many(d.scope, d.claims.ids(d.scope, [:proposed])),
          c.area == "cantina",
          do: c

    decide(w, claim.id, %{"action" => "reject", "reason" => "Badges go to security."})
    :ok
  end

  defp asked_for_access(w) do
    request = %{
      "action" => "request",
      "requestId" => req(),
      "area" => "finanzas",
      "reason" => "To close the month."
    }

    %{"id" => id} = asker(w, "access", request)
    decide(w, id, %{"action" => "approve", "validUntil" => "2027-06-30T00:00:00Z"})
    :ok
  end

  defp declined_onboarding(w) do
    asker(w, "onboarding", %{"action" => "decline"})
    :ok
  end

  # somebody who had works, wrote in them and was told things, and is gone
  defp removed_member(w) do
    token = member(w.network, "leaver", :person, ["role:boss"], nil, false)
    w = put_in(w.tokens["leaver"], token)
    as = fn tool, args -> NoLeakWorld.ok(NoLeakWorld.as(w, "leaver", tool, args)) end

    work = %{
      "action" => "create",
      "requestId" => req(),
      "area" => "publica",
      "title" => "Hand over the keys",
      "assignees" => ["leaver"]
    }

    %{"workId" => id} = boss(w, "work", work)
    as.("work", %{"action" => "note", "requestId" => req(), "id" => id, "note" => "Half done."})

    handoff = %{"action" => "send", "requestId" => req(), "to" => "boss", "text" => "My keys."}
    as.("handoff", Map.put(handoff, "claimId", w.ids["pub_claim"]))
    as.("subscribe", %{"requestId" => req(), "target" => %{"area" => "publica"}})
    as.("onboarding", %{"action" => "decline"})

    RemoveMember.run(%{actor: w.admin.actor, network: w.network, actor_id: "leaver"})
    |> ok!()
  end

  defp roles(w) do
    create = %{
      "action" => "create",
      "requestId" => req(),
      "name" => "Auditor",
      "matrix" => [%{"area" => "finanzas", "level" => "read"}]
    }

    boss(w, "role", create)

    assign = %{
      "action" => "assign",
      "requestId" => req(),
      "actorId" => "asker",
      "roles" => ["role:auditor"],
      "until" => "2027-06-30T00:00:00Z",
      "reason" => "The audit."
    }

    boss(w, "role", assign)

    boss(w, "role", %{
      "action" => "unassign",
      "requestId" => req(),
      "actorId" => "asker",
      "roles" => ["role:auditor"],
      "reason" => "Over."
    })

    # what a caller names a request is its own text
    chosen = ~s(<visitor> "first" ) <> req()
    boss(w, "role", %{"action" => "create", "requestId" => chosen, "name" => "Visitor"})

    DeleteRole.run(%{
      actor: TejenteWeb.RolesAdmin.acting(w.admin.actor),
      network: w.network,
      role_id: "role:visitor"
    })
    |> ok!()
  end

  defp area_visibility(w) do
    UpdateAreaVisibility.run(%{
      actor: w.admin.actor,
      network: w.network,
      area_id: "finanzas",
      visibility: "discoverable"
    })
    |> ok!()
  end

  defp external_system(w) do
    d = Composition.scheduled_deps(w.network)

    # its PIN and test calls nobody
    RecordingSender.use_in_test()

    {:ok, %{system: %{id: id}, delivery: %{pin: pin}}} =
      Register.run(d, w.admin.actor, %{
        request_id: req(),
        name: "Builder",
        url: "https://builder.example.com/hook",
        areas: :all,
        ip: unique("ip"),
        mail?: true
      })

    d = Composition.scheduled_deps(w.network)
    {:ok, %{outcome: %{result: :ok}}} = ConfirmPin.run(d, w.admin.actor, %{id: id, pin: pin})
    :ok
  end

  defp in_spanish(w) do
    RenameNetwork.run(%{
      actor: w.admin.actor,
      network: w.network,
      name: "Estudio Muñoz & O'Donnell — España"
    })
    |> ok!()

    claim(w, "El señor O'Donnell abre el almacén los miércoles a las ocho.", %{})
    :ok
  end

  defp apostrophe_member(w) do
    id = Ecto.UUID.generate()
    email = "o'donnell-#{System.unique_integer([:positive])}@example.com"
    :ok = RegisterUser.run(%{id: id, email: email, password: "correct horse battery"})
    add_member(w.network, %{id: id}, "odonnell", [], true)
    email
  end

  defp ok!(:ok), do: :ok
  defp ok!({:ok, _}), do: :ok
end
