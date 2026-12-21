defmodule Tejente.Knowledge.Test.Fixture do
  @moduledoc """
  Reference scenario: an architecture studio with three
  areas, in the default network `"acme"`. Most use case tests run here
  (ADR-031). `env` is the world; `d` the deps of `acme`.
  """
  alias Tejente.Knowledge.Shared.Domain.{Area, Tx, WritePolicy}
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Knowledge.Test.InMemory
  alias Tejente.Knowledge.Test.InMemory.{Env, Notifier, OMap}

  @network "acme"

  def network, do: @network

  def policy(fields),
    do:
      struct!(
        WritePolicy,
        Keyword.merge([level: :reviewed, default_visibility: "internal"], fields)
      )

  def areas do
    [
      %Area{
        id: "regulations",
        owner: "role:technical-architect",
        policy:
          policy(level: :protected, ttl: "P6M", official_source: true, escalation_deadline: "P7D")
      },
      %Area{
        id: "building-solutions",
        owner: "role:site-manager",
        steward: "role:quality-lead",
        policy:
          policy(
            level: :reviewed,
            ttl: "P1Y",
            forbidden_data: ["email"],
            delegations: [%{to: "agent:prices", actions: ["renew"]}]
          )
      },
      %Area{id: "projects", owner: "role:partner", policy: policy(level: :open)}
    ]
  end

  def actors do
    [
      %{id: "luis", kind: :person, roles: ["role:technical-architect"]},
      %{id: "ana", kind: :person, roles: ["role:site-manager"]},
      %{id: "marta", kind: :person, roles: ["role:partner"]},
      %{id: "pedro", kind: :person, roles: ["role:employee"]},
      %{id: "rosa", kind: :person, roles: ["role:quality-lead"]},
      %{id: "eva", kind: :person, roles: ["role:auditor"]},
      %{id: "agent:prices", kind: :agent, roles: []},
      %{id: "agent:minutes", kind: :agent, roles: ["role:site-manager"]}
    ]
  end

  @owner_of %{"regulations" => "luis", "building-solutions" => "ana", "projects" => "marta"}
  def owner_of(area), do: Map.fetch!(@owner_of, area)

  @doc "A fresh world with `acme`; options: `:config`, `:now`, `:areas`, `:actors`, `:access`."
  def setup(opts \\ []) do
    env =
      Env.start(
        networks: %{
          @network => %{
            areas: opts[:areas] || areas(),
            actors: opts[:actors] || actors(),
            access: opts[:access]
          }
        },
        now: opts[:now]
      )

    %{env: env, d: InMemory.deps(env, @network, Map.new(opts[:config] || %{}))}
  end

  def req, do: "req-#{System.unique_integer([:positive, :monotonic])}"

  @doc "A propose command: official source in `regulations`, excerpt = text."
  def cmd(fields) do
    fields = Map.new(fields)

    Map.merge(
      %{
        request_id: req(),
        type: :new,
        source: %{
          location: "drive://minutes/2026-12-04.pdf",
          excerpt: fields.text,
          official: fields.area == "regulations"
        }
      },
      fields
    )
  end

  @doc "Proposes and, if queued, approves with the area owner. Returns the active claim id."
  def active_claim(%{d: d}, fields) do
    fields = Map.new(fields)
    author = if fields.area == "projects", do: "marta", else: "pedro"
    {:ok, r} = Tejente.Knowledge.Test.LegacyPointer.propose(d, author, cmd(fields))

    case r do
      %{status: :published, claim_id: id} -> id
      %{status: :queued, claim_id: id} -> approve(d, fields, id)
      other -> raise "Unexpected #{inspect(other)}"
    end
  end

  defp approve(d, fields, id) do
    decide = Module.concat([Tejente.Knowledge.Claims.Application, Decide])

    {:ok, res} =
      decide.run(d, owner_of(fields.area), %{request_id: req(), ids: [id], action: :approve})

    [first | _] = res.results
    if !first.ok, do: raise("Approve failed: #{inspect(first)}")
    if fields[:type] == :change, do: fields.about, else: id
  end

  def link(%{d: d}, from, to, type \\ :depends_on),
    do: d.graph.add(tx(d), %{from: from, to: to, type: type})

  @doc "Runs the delivery process, then returns what `recipient` received."
  def delivered(%{d: d, env: env}, recipient) do
    {:ok, _} = DeliverNotices.run(d)
    Notifier.to(env, recipient)
  end

  @doc "A transaction handle for direct store writes in tests."
  def tx(d), do: Tx.new(d.scope, [])

  def db(%{d: d}), do: Env.db(d.scope)
  def event_types(world), do: Enum.map(db(world).events, & &1.type)
  def claim(world, id), do: OMap.get(db(world).claims, id)
end
