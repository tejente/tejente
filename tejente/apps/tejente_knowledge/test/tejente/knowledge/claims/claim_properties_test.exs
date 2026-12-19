defmodule Tejente.Knowledge.Claims.ClaimPropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause, as: Cause

  @roots ~w(claim_1 claim_2 claim_3)
  @origins [:change, :archive, :expiry, :dispute, :source_changed]

  defp cause do
    gen all(
          root <- member_of(@roots),
          origin <- member_of(@origins),
          ref <- one_of([constant(nil), member_of(~w(v2 dispute_1 dispute_2))])
        ) do
      Cause.new(root, origin, ref)
    end
  end

  defp operation do
    one_of([
      tuple({constant(:add), cause()}),
      tuple({constant(:renew), member_of(@roots)}),
      tuple({constant(:dispute_resolved), member_of(~w(dispute_1 dispute_2))})
    ])
  end

  defp apply_op(claim, {:add, cause}), do: Claim.add_suspicion(claim, cause)
  defp apply_op(claim, {:renew, root}), do: Claim.clear_suspicion(claim, Cause.renewal_of(root))

  defp apply_op(claim, {:dispute_resolved, id}),
    do: Claim.clear_suspicion(claim, Cause.dispute_of(id))

  property "CL4 invariant 9: an active claim is active iff it has no suspicion causes, after any sequence" do
    start = %Claim{id: "claim_0", state: :active, suspicion_causes: []}

    check all(ops <- list_of(operation(), max_length: 30)) do
      claim = Enum.reduce(ops, start, &apply_op(&2, &1))
      assert claim.state in [:active, :suspect]
      assert claim.state == :active == (claim.suspicion_causes == [])
      assert claim.suspicion_causes == Enum.uniq(claim.suspicion_causes)
    end
  end
end
