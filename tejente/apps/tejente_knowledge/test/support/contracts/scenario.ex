defmodule Tejente.Knowledge.Test.Contracts.Scenario do
  @moduledoc """
  A few complete flows through the use cases, so
  that adapters are also checked working together. Areas and actors of their
  own; `stores` are put over the in-memory adapters.
  """
  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, Notifier}

  @norm "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @owner %{"regulations" => "luis", "building" => "ana", "projects" => "marta"}

  def norm, do: @norm
  def wool, do: @wool

  def areas do
    [
      %Area{
        id: "regulations",
        owner: "role:architect",
        policy: Fixture.policy(level: :protected, ttl: "P6M", escalation_deadline: "P7D")
      },
      %Area{
        id: "building",
        owner: "role:manager",
        steward: "role:quality",
        policy: Fixture.policy(ttl: "P1Y")
      },
      %Area{id: "projects", owner: "role:partner", policy: Fixture.policy(level: :open)}
    ]
  end

  def actors do
    [
      %{id: "luis", kind: :person, roles: ["role:architect"]},
      %{id: "ana", kind: :person, roles: ["role:manager"]},
      %{id: "marta", kind: :person, roles: ["role:partner"]},
      %{id: "pedro", kind: :person, roles: ["role:employee"]},
      %{id: "eva", kind: :person, roles: ["role:auditor"]}
    ]
  end

  def new(stores) do
    w = Fixture.setup(areas: areas(), actors: actors())
    %{d: struct!(w.d, stores), env: w.env}
  end

  def advance_days(s, n), do: Clock.advance_days(s.env, n)

  def proposal(area, text, fields \\ []) do
    Map.merge(
      %{
        request_id: Fixture.req(),
        type: :new,
        area: area,
        text: text,
        source: %{location: "drive://minutes.pdf", excerpt: text, official: true}
      },
      Map.new(fields)
    )
  end

  def decide_on(s, actor, id, action, fields \\ []) do
    cmd = Map.merge(%{request_id: Fixture.req(), ids: [id], action: action}, Map.new(fields))
    {:ok, %{results: [result]}} = Decide.run(s.d, actor, cmd)
    result
  end

  @doc "Proposes and, if queued, approves. Returns the claim id."
  def publish(s, area, text, fields \\ []) do
    owner = Map.fetch!(@owner, area)
    {:ok, r} = Propose.run(s.d, owner, proposal(area, text, fields))

    if r.status == :queued do
      %{ok: true} = decide_on(s, owner, r.claim_id, :approve)
    end

    r.claim_id
  end

  def state_of(s, id), do: s.d.claims.get(s.d.scope, id).state

  def notices_for(s, recipient) do
    {:ok, _} = DeliverNotices.run(s.d)

    s.env
    |> Notifier.to(recipient)
    |> Enum.flat_map(fn x -> Enum.map(x.notice.items, & &1.summary) end)
  end

  def events(s), do: s.d.events.read(s.d.scope, %{}) |> Enum.map(& &1.type)
end
