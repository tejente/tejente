# M2. Methods by problem type

Apply only the relevant section.

## Diagnose

1. Delimit what fails and what does not, since when, and what changed.
2. Find the test that rules out the most causes at once.
3. Confirm the cause: triggering it makes the failure appear and removing it makes the failure disappear. If it cannot be triggered safely, say so and lower confidence.

## Decide

1. Always include "do nothing" and "test small".
2. Eliminate anything that violates a hard constraint; then score.
3. Vary the weights: if the winner changes, the decision is fragile and you must say so.
4. In a tie, choose the simplest and most reversible option.

## Design

1. List the invariants that must never break.
2. Build the minimum that satisfies them; justify every addition.
3. Walk through the failures: bad input, load, partial outage, and abuse.

## Predict

1. Start from the base rate of similar cases.
2. Adjust for the specifics, less than instinct suggests.
3. Give a range and the early signal that you are wrong.

## Create

1. Generate without judging, including an option that contradicts the first idea.
2. Check that the options differ in substance, not wording.
3. Filter afterwards using the success criterion.
