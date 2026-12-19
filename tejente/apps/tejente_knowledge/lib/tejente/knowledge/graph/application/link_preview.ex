defmodule Tejente.Knowledge.Graph.Application.LinkPreview do
  @moduledoc """
  link preview (web only, MG9, plan D6): what `Link` would do, said before sending, because `Link`
  has no dry run. It makes the same checks and writes nothing.

  `cmd`: `from`, `to` and `type`, as `Link` takes them. Returns `{:ok, %{allowed, cycle, exists,
  inherits, reaches, hidden}}`, or the error `Link` would answer. `inherits` are the causes the
  source would take from the target (`origin` and `root`, the root `nil` when the actor cannot see
  it); when there are any, `reaches` counts the claims depending on the source that would become
  suspect with it and that the actor can see, and `hidden` the ones it cannot.
  """
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, SuspicionCause}

  # the links a cascade follows (and that carry causes)
  @cascade_links [:depends_on, :uses]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> preview(d, actor_id, cmd) end)

  defp preview(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    {from, to} = Link.check!(d, actor, cmd)

    cycle =
      cmd.type == :depends_on and d.graph.has_path?(d.scope, cmd.to, cmd.from, [:depends_on])

    exists = d.graph.exists?(d.scope, %{from: cmd.from, to: cmd.to, type: cmd.type})

    inherits =
      if cycle or exists or is_nil(from) or cmd.type not in @cascade_links,
        do: [],
        else: new_causes(d, from, to)

    {reaches, hidden} = if inherits == [], do: {0, 0}, else: reach(d, actor, from.id)

    %{
      allowed: not cycle,
      cycle: cycle,
      exists: exists,
      inherits: Enum.map(inherits, &named(d, actor, &1)),
      reaches: reaches,
      hidden: hidden
    }
  end

  defp new_causes(d, from, to) do
    d
    |> Link.causes_of(to, d.scope)
    |> Enum.reject(fn cause ->
      Enum.any?(from.suspicion_causes, &SuspicionCause.same?(&1, cause))
    end)
  end

  # Visibility depends only on the area and the claim's `visibility` (D4): ask once per pair.
  defp reach(d, actor, from_id) do
    walked =
      d.graph.walk(d.scope, from_id, %{
        direction: :down,
        depth: d.config.max_cascade_depth,
        types: @cascade_links
      })

    d.scope
    |> d.claims.facets(Enum.map(walked, & &1.node))
    |> Enum.frequencies_by(&Map.take(&1, [:area, :visibility]))
    |> Enum.reduce({0, 0}, fn {facet, count}, {seen, unseen} ->
      if Context.can_see?(d, actor, facet),
        do: {seen + count, unseen},
        else: {seen, unseen + count}
    end)
  end

  # A cause names its root claim: only to a member who can see it.
  defp named(d, actor, cause) do
    root = d.claims.get(d.scope, cause.root)
    visible? = root != nil and Context.can_see?(d, actor, root)
    %{origin: cause.origin, root: if(visible?, do: cause.root)}
  end
end
