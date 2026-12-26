# M1. Decompose

1. Build a graph: each node is a subproblem and each edge means "needs".
2. Give each node an input, an output, and an acceptance test.
3. If there is a cycle, fix a provisional assumption, solve, and iterate.
4. Among the nodes that can already be tackled, start with the riskiest one: if it is going to fail, make it fail early.
5. When integrating, test the joins: correct parts can still fit together badly.

**Output:** each part can be checked without solving the others.
