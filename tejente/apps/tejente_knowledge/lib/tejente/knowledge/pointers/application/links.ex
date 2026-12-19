defmodule Tejente.Knowledge.Pointers.Application.Links do
  @moduledoc false
  # What `link`, `unlink`, `retire` and the history share: the claim or entity a link starts from, and whether
  # the reader sees it (PT17, PT25). A missing one and a hidden one are the same.
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  # A claim that answers, or that may answer once its owner approves it.
  @linkable [:proposed, :active, :suspect, :disputed, :expired]

  @doc "The claim or entity of a link, when the actor sees it: `{:ok, %{area, thing}}` or `:error`."
  def fetch(%Deps{} = d, actor, :claim, id, reader) do
    with %{} = claim <- d.claims.get(reader, id),
         true <- Context.can_see?(d, actor, claim) do
      {:ok, %{area: claim.area, thing: claim}}
    else
      _ -> :error
    end
  end

  def fetch(%Deps{} = d, actor, :entity, id, reader) do
    with %Entity{} = entity <- d.entities.get(reader, id),
         true <- Context.can_see_area?(d, actor, entity.area) do
      {:ok, %{area: entity.area, thing: entity}}
    else
      _ -> :error
    end
  end

  @doc "Whether the actor sees the origin of a link."
  def seen?(%Deps{} = d, actor, type, id, reader),
    do: match?({:ok, _}, fetch(d, actor, type, id, reader))

  @doc "The claim or entity the actor may hang on a pointer, or the error that says why not."
  def source!(%Deps{} = d, actor, type, id, reader) do
    case fetch(d, actor, type, id, reader) do
      {:ok, source} -> linkable!(type, id, source)
      :error -> Context.fail!(:not_found, "#{type} #{id} not found")
    end
  end

  defp linkable!(:claim, id, %{thing: claim} = source) do
    cond do
      claim.kind != :claim ->
        Context.fail!(:invalid_target, "#{id} is a #{claim.kind}: only a claim takes a pointer")

      claim.state not in @linkable ->
        Context.fail!(:invalid_target, "Claim #{id} is #{claim.state}: it takes no pointer")

      true ->
        source
    end
  end

  defp linkable!(:entity, id, %{thing: %Entity{merged_into: into}} = source) do
    if into,
      do: Context.fail!(:entity_merged, "Entity #{id} was merged into #{into}: use that one"),
      else: source
  end
end
