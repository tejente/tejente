defmodule Tejente.Knowledge.Shared.Domain.Ports.AccessControl do
  @moduledoc """
  Who may see, decide and audit inside a network (ADR-024/032). Actors come from memberships; owners are
  always roles.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type actor :: %{
          required(:id) => String.t(),
          required(:kind) => :person | :agent,
          required(:roles) => [String.t()],
          # the membership flag of a network administrator (ADR-083); absent means false
          optional(:admin) => boolean()
        }
  @type item :: %{area: String.t(), context: [String.t()], visibility: String.t()}

  @doc "The actor of the network, or an error for an unknown one."
  @callback resolve(Scope.t(), actor_id :: String.t()) ::
              {:ok, actor()} | {:error, :unknown_actor}

  @doc "Every actor of the network, to know who a rule applies to (the skill library's follow-up)."
  @callback actors(Scope.t()) :: [actor()]

  @doc "Most restrictive of area, context and claim visibility."
  @callback can_see?(Scope.t(), actor(), item()) :: boolean()

  @doc "Owner role of the area, or a delegation covering the action."
  @callback can_decide?(Scope.t(), actor(), area :: String.t(), action :: String.t()) :: boolean()

  @doc "What the actor may do in the area (`EffectiveLevel`, ADR-065); `nil` when it has no access."
  @callback level(Scope.t(), actor(), area :: String.t()) ::
              Tejente.Knowledge.Shared.Domain.EffectiveLevel.level() | nil

  @doc "Whether the actor may read the query log."
  @callback can_audit?(Scope.t(), actor()) :: boolean()

  @doc """
  Whether the area exists for the actor only as a door (DS2, ADR-068): its visibility is `discoverable`
  and the actor cannot read it. `false` for an area the actor reads, for an `invisible` one and for one
  that does not exist.
  """
  @callback door?(Scope.t(), actor(), area :: String.t()) :: boolean()
  @doc "Whether the network has the role: in its catalog, held by somebody or named by an area (ADR-080)."
  @callback role?(Scope.t(), role :: String.t()) :: boolean()
end
