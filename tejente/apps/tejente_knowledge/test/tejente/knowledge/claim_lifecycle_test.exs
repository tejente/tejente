defmodule Tejente.Knowledge.Claims.ClaimLifecycleTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause, as: Cause

  defp base(fields \\ []) do
    struct!(
      Claim,
      Keyword.merge(
        [
          id: "claim_1",
          version: 1,
          text: "t",
          type: :fact,
          kind: :claim,
          area: "a",
          context: [],
          scope: %{},
          owner: "role:o",
          source: %{
            mode: :reference,
            location: "l",
            excerpt_fingerprint: "f",
            captured_at: ~U[1970-01-01 00:00:00Z]
          },
          valid_from: ~U[1970-01-01 00:00:00Z],
          state: :active,
          suspicion_causes: [],
          visibility: "internal",
          author: "x",
          origin: :manual
        ],
        fields
      )
    )
  end

  describe "claim lifecycle: suspicion causes" do
    test "CL1 adding the same cause twice is idempotent" do
      cause = Cause.new("claim_9", :change, "v2")
      once = Claim.add_suspicion(base(), cause)
      assert Claim.add_suspicion(once, cause) === once
      assert once.state == :suspect
    end

    test "CL2 renewal of a root never clears a dispute cause from that root" do
      c =
        base(
          state: :suspect,
          suspicion_causes: [
            Cause.new("claim_9", :change, "v2"),
            Cause.new("claim_9", :dispute, "dispute_3")
          ]
        )

      assert %Claim{
               state: :suspect,
               suspicion_causes: [%Cause{root: "claim_9", origin: :dispute, ref: "dispute_3"}]
             } =
               Claim.clear_suspicion(c, Cause.renewal_of("claim_9"))
    end

    test "CL3 a dispute clears only its own causes" do
      c =
        base(
          state: :suspect,
          suspicion_causes: [
            Cause.new("claim_9", :dispute, "dispute_1"),
            Cause.new("claim_8", :dispute, "dispute_2")
          ]
        )

      assert Claim.clear_suspicion(c, Cause.dispute_of("dispute_1")).suspicion_causes == [
               Cause.new("claim_8", :dispute, "dispute_2")
             ]
    end

    test "CL4 returns to active only when no cause is left" do
      c = base(state: :suspect, suspicion_causes: [Cause.new("claim_9", :archive)])
      assert Claim.clear_suspicion(c, Cause.renewal_of("claim_9")).state == :active
    end
  end
end
