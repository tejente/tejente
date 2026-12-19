defmodule Tejente.Knowledge.Test.SimulationFixture do
  @moduledoc """
  The architecture-studio simulation network (the plan in the custody document
  «Plan de simulación: estudio de arquitectura»): seven areas with per-role
  visibility and TTLs, eight actors, one admin (dirección).

  This fixture exercises the product's deterministic rules as an ExUnit scenario
  suite, at the use-case level: actors are plain domain actors of the in-memory
  world, so the simulation needs no accounts, API keys, tokens or MCP edge. Each
  test builds its own world with `setup/1`, like the other use case tests.

  The non-deterministic part of the simulation — real embeddings, and whether a
  real assistant obeys `outcome: none`, `guidance` and a pointer's `instruction`
  — is out of scope here and belongs to the end-to-end script.
  """
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Shared.Domain.{Area, Tx, WritePolicy}
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Knowledge.Test.InMemory
  alias Tejente.Knowledge.Test.InMemory.{Env, Notifier, OMap}

  @network "estudio-arquitectura"

  def network, do: @network

  def policy(fields),
    do:
      struct!(
        WritePolicy,
        Keyword.merge([level: :reviewed, default_visibility: "internal"], fields)
      )

  @doc "The seven areas of the studio, with their write policies (the simulation plan)."
  def areas do
    [
      %Area{id: "estudio", owner: "role:direccion", policy: policy(level: :open)},
      %Area{id: "proyectos", owner: "role:direccion", policy: policy(level: :reviewed)},
      %Area{
        id: "normativa",
        owner: "role:direccion",
        policy: policy(level: :reviewed, ttl: "P180D")
      },
      %Area{id: "detalles", owner: "role:proyectos", policy: policy(level: :open)},
      %Area{
        id: "presupuestos",
        owner: "role:direccion",
        policy: policy(level: :reviewed, ttl: "P90D", default_visibility: "role:presupuestos")
      },
      %Area{
        id: "finanzas",
        owner: "role:direccion",
        policy: policy(level: :protected, default_visibility: "role:direccion")
      },
      %Area{
        id: "personas",
        owner: "role:direccion",
        policy: policy(level: :protected, default_visibility: "role:direccion")
      },
      %Area{
        id: "estructuras",
        owner: "role:direccion",
        policy: policy(level: :open, default_visibility: "role:colaborador")
      }
    ]
  end

  @doc "The eight fictitious employees. `estructurista` is an agent; the rest are persons."
  def actors do
    [
      %{id: "socia_directora", kind: :person, roles: ["role:direccion"]},
      %{id: "socio_tecnico", kind: :person, roles: ["role:direccion"]},
      %{id: "arquitecta_proyectos", kind: :person, roles: ["role:proyectos"]},
      %{id: "arquitecto_obra", kind: :person, roles: ["role:obra"]},
      %{id: "tecnica_presupuestos", kind: :person, roles: ["role:presupuestos"]},
      %{id: "administrativa", kind: :person, roles: ["role:administracion"]},
      %{id: "becario", kind: :person, roles: ["role:proyectos"]},
      %{id: "estructurista", kind: :agent, roles: ["role:colaborador"]}
    ]
  end

  # Areas whose policy demands an official source (level `protected`).
  @protected ~w(finanzas personas)

  # The actor who proposes by default in each area (overridable with `:author`).
  @area_author %{
    "estudio" => "administrativa",
    "proyectos" => "arquitecta_proyectos",
    "normativa" => "socio_tecnico",
    "detalles" => "arquitecto_obra",
    "presupuestos" => "tecnica_presupuestos",
    "finanzas" => "socia_directora",
    "personas" => "socia_directora",
    "estructuras" => "estructurista"
  }

  # The actor who owns (decides in) each area: a person holding the owner role.
  @area_owner %{
    "estudio" => "socia_directora",
    "proyectos" => "socio_tecnico",
    "normativa" => "socio_tecnico",
    "detalles" => "arquitecta_proyectos",
    "presupuestos" => "socia_directora",
    "finanzas" => "socia_directora",
    "personas" => "socia_directora",
    "estructuras" => "socia_directora"
  }

  def author_of(area), do: Map.fetch!(@area_author, area)
  def owner_of(area), do: Map.fetch!(@area_owner, area)

  @doc "A fresh world with the studio network; options: `:config`, `:now`, `:areas`, `:actors`."
  def setup(opts \\ []) do
    env =
      Env.start(
        networks: %{
          @network => %{areas: opts[:areas] || areas(), actors: opts[:actors] || actors()}
        },
        now: opts[:now]
      )

    %{env: env, d: InMemory.deps(env, @network, Map.new(opts[:config] || %{}))}
  end

  def req, do: "sim-#{System.unique_integer([:positive, :monotonic])}"

  @doc "A propose command for the studio; official source in protected areas."
  def cmd(fields) do
    fields = Map.new(fields)

    Map.merge(
      %{
        request_id: req(),
        type: :new,
        source: %{
          location: "drive://estudio/#{fields.area}-nota.md",
          excerpt: fields.text,
          official: fields.area in @protected
        }
      },
      fields
    )
  end

  @doc "Proposes and, if queued, approves with the area owner. Returns the active claim id."
  def active_claim(%{d: d} = w, fields) do
    fields = Map.new(fields)
    author = fields[:author] || author_of(fields.area)

    {:ok, r} = Tejente.Knowledge.Test.LegacyPointer.propose(d, author, cmd(fields))

    case r do
      %{status: :published, claim_id: id} -> id
      %{status: :queued, claim_id: id} -> approve(w, fields, id)
      other -> raise "Unexpected propose result #{inspect(other)}"
    end
  end

  @doc "Approves a queued proposal as the area owner, returning the active claim id."
  def approve(%{d: d}, fields, id) do
    {:ok, res} =
      Decide.run(d, owner_of(fields.area), %{request_id: req(), ids: [id], action: :approve})

    [first | _] = res.results
    if !first.ok, do: raise("Approve failed: #{inspect(first)}")
    if fields[:type] == :change, do: fields.about, else: id
  end

  @doc "Declares a link between a claim (or external node) and a claim, as `actor`."
  def link(%{d: d}, actor, from, to, type \\ :depends_on) do
    {:ok, _} = Link.run(d, actor, %{request_id: req(), from: from, to: to, type: type})
    :ok
  end

  @doc "Runs the delivery process, then returns what `recipient` received."
  def delivered(%{d: d, env: env}, recipient) do
    {:ok, _} = DeliverNotices.run(d)
    Notifier.to(env, recipient)
  end

  @doc "A transaction handle for direct store reads in tests."
  def tx(d), do: Tx.new(d.scope, [])

  def db(%{d: d}), do: Env.db(d.scope)
  def claim(w, id), do: OMap.get(db(w).claims, id)
  def gap(w, id), do: OMap.get(db(w).gaps, id)
  def import_job(w, id), do: OMap.get(db(w).imports, id)
  def event_types(w), do: Enum.map(db(w).events, & &1.type)
end
