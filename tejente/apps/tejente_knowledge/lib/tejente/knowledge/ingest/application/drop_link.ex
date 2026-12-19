defmodule Tejente.Knowledge.Ingest.Application.DropLink do
  @moduledoc """
  drop_link: whoever decides on the area of a proposal removes a link an ingest suggested for it
  before approving (IN16). The link waits in the import job, by the `ref` of each proposal, so the
  job is all that changes: no claim, no edge and no event.

  `cmd`: `request_id`, `id` (the proposal the link leaves) and `to` (the claim it points to, of the same import or of
  the network).
  Returns `{:ok, %{dropped: 1}}` or `{:error, %DomainError{}}`. The drop is counted in the job
  (`links_removed`), which is how a network sees whether its reviewers keep what is suggested.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> drop(d, actor_id, cmd) end)

  defp drop(d, actor_id, cmd) do
    key = Context.idempotency_key("drop_link", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> drop_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp drop_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    first = proposal!(d, actor, cmd.id)
    :ok = Context.authorize(d, actor, first.area, "approve")

    to = visible!(d, actor, cmd.to)
    areas = Enum.uniq([job!(d, first).area, first.area])

    # The proposal and the job are read again under the locks of their areas: the import may be
    # writing the next segment, or the proposal may be approved, while the reviewer decides.
    d.uow.in_areas(d.scope, areas, fn tx ->
      from = proposal!(d, actor, cmd.id, tx)
      write_drop(d, tx, from, job!(d, from, tx), to, key)
    end)
  end

  defp write_drop(d, tx, from, job, to, key) do
    # A link to a claim of the network travels with the proposal; one to a claim of the same import
    # waits in the job by `ref`, and only a claim of this import has one of its refs.
    {pending_gone, pending_kept} =
      Enum.split_with(from.pending_links || [], &(Claim.pending_target(&1) == to.id))

    to_ref = if to.import && to.import[:job] == job.id, do: to.import[:ref]

    {job_gone, job_kept} =
      Enum.split_with(job.links || [], &(&1.from == from.import[:ref] and &1.to == to_ref))

    dropped = length(pending_gone) + length(job_gone)
    if dropped == 0, do: Context.fail!(:not_found, "#{from.id} has no suggested link to #{to.id}")

    counts = Map.update(job.counts, :links_removed, dropped, &(&1 + dropped))
    proposal = %{from | pending_links: if(pending_kept == [], do: nil, else: pending_kept)}
    result = %{dropped: dropped}

    :ok = save_proposal(d, tx, proposal, pending_gone)
    :ok = d.imports.save(tx, %{job | links: job_kept, counts: counts})
    :ok = d.idempotency.save(tx, key, result)
    result
  end

  defp save_proposal(_d, _tx, _proposal, []), do: :ok
  defp save_proposal(d, tx, proposal, _gone), do: d.claims.save(tx, proposal)

  defp proposal!(d, actor, id, reader \\ nil) do
    claim = visible!(d, actor, id, reader)

    if claim.state != :proposed,
      do:
        Context.fail!(
          :invalid_state,
          "#{id} is #{claim.state}: only a proposal has links to drop"
        )

    claim
  end

  defp visible!(d, actor, id, reader \\ nil) do
    claim = d.claims.get(reader || d.scope, id)

    if claim && Context.can_see?(d, actor, claim),
      do: claim,
      else: Context.fail!(:not_found, "Claim #{id} not found")
  end

  defp job!(d, claim, reader \\ nil) do
    job_id = claim.import && claim.import[:job]

    case job_id && d.imports.get(reader || d.scope, job_id) do
      nil -> Context.fail!(:not_found, "#{claim.id} does not come from an import")
      job -> job
    end
  end
end
