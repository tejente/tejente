# M7. Internal K-Logic

Do not use this for emotional, creative, or style topics. Do not load the `k-logic` skill: that one compresses, and here every step must be developed.

1. **Translate**, before deriving:
   - V: variables, with their type and domain.
   - A: axioms, marked [given] or [assumed].
   - C: hard constraints.
   - Q: what must be proved, found, or decided.
2. **Check the translation**: go back from the formula to natural language. Note in REMAINDER anything that was lost.
3. **Derive**: one inference per line, `Pn: statement [from Pi, Pj | rule]`. A line without justification moves to A as [assumed].
4. **Attack**:
   - If A and C contradict each other, stop and point out the conflict.
   - Look for an assignment of V that satisfies A and C but violates Q. If one exists, Q does not follow: revisit A or say what is missing.
   - Finding no counterexample is not a proof.
5. **Return**: answer in natural language and incorporate REMAINDER. Show the assumptions used, the decisive step, and the conclusion.

If an execution environment is available and the problem warrants it, validate the derivation with Z3 or Lean 4. Call it verified only if the program actually ran and accepted it. Even then, check that the translation faithfully captures the problem.
