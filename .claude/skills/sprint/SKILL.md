---
name: sprint
description: Plan and orchestrate sprints stored in the repo under docs/sprints/queue, running, blocked and done. Use it when the user invokes /sprint; for autonomous chained execution with Goal Mode use the sprint-goals skill.
argument-hint: "[new <idea> | status | run-next | unblock <id> [answer] | retry <id> | cancel <id> | init]"
---

# Sprint

Manage sprints as versioned Markdown files inside the repo.
State lives in folders; do not rely on remembering previous conversations.

Arguments received: `$ARGUMENTS`

## Standing rules

- Sprints live in `docs/sprints/queue/`, `docs/sprints/running/`, `docs/sprints/blocked/`,
  `docs/sprints/done/` and `docs/sprints/cancelled/` at the repo root.
- Always use the deterministic script to list, validate, choose and move sprints:

  ```bash
  python3 .claude/skills/sprint/scripts/sprint.py <command>
  ```

  Do not move state files by hand and do not pick the next sprint "by eye".
- Never run two sprints at the same time.
- Never repeat a sprint that is in `running/`, `done/` or `cancelled/`.
- Never force a merge, skip CI or disable branch protections.
- Before the first commit, check that `git config --get core.hooksPath` prints
  `.githooks`; if not, run `git config core.hooksPath .githooks`. The hook runs
  the same commitlint as CI: fix the subject, never use `--no-verify`.
- When a product decision is unresolved, do not invent it: block the sprint
  with the reason and tell the user.
- Do not touch production, secrets, credentials or deployment configuration
  unless the sprint explicitly asks for it.
- If the orchestrator's working tree is dirty or not on the base branch, stop
  and warn. Do not stash, reset or run a destructive checkout on your own.

## `/sprint init`

1. Run `python3 .claude/skills/sprint/scripts/sprint.py init`.
2. Check that `.claude/agents/sprint-executor.md` and
   `.claude/agents/sprint-reviewer.md` exist. If they are missing, warn: the
   skill is not fully installed.
3. Report the structure that was created and the next step: `/sprint new <idea>`.

## `/sprint new <idea>`

Plan with the user; do not implement code.

1. Read the template in `.claude/skills/sprint/template.md`.
2. Explore the repo just enough to ground the plan: affected code, existing
   tests, conventions and the project's real verification commands.
3. Ask only what is missing to fill the template without inventing anything:
   objective, in/out of scope, decisions, verifiable acceptance criteria and
   risks. If the sprint is large (estimate L), propose splitting it before
   queueing it.
4. Ask for the next id with `sprint.py new-id` and write the full file at
   `docs/sprints/queue/<id>-<slug>.md`.
5. Validate it with `sprint.py validate <id>`. If open questions or
   unverifiable criteria remain, do not queue it: resolve them with the user
   first.
6. Show the sprint and wait for approval before committing.
7. After approval, commit only that file on the base branch (`dev` unless the
   project uses another one) with the message
   `chore(sprint): queue <id> <title>` and push. If the base branch does not
   accept direct commits, open a small PR with only the sprint file and say so
   clearly.

## `/sprint status`

Run `sprint.py status` and summarise in a few lines: what is running now, what
is queued by priority, what is blocked and waiting for a decision, and what
finished recently. Do not change anything.

## `/sprint run-next`

Runs a single manual pass. For autonomous chained execution with Goal Mode use
the `sprint-goals` skill (`/sprint-goals start`).
You act as the orchestrator; you do not implement code yourself.

### 1. Preparation

- Work from a clean checkout of the base branch (`dev` by default). If it is
  dirty or on another branch, stop and warn.
- `git fetch origin` and update the base branch by fast-forward only.
- Run `sprint.py status`. If a sprint is in `running/`, check its state
  (branch, PR, CI) and continue tracking it; do not start another one.

### 2. Claim the next sprint

- Run `sprint.py claim-next`. The script picks the eligible sprint with the
  highest priority (dependencies in `done/`), atomically moves it to
  `running/`, updates its frontmatter and returns its data as JSON.
- If none is eligible, finish without doing anything and without warning.
- Commit only that move on the base branch with
  `chore(sprint): start <id>` and push. If the push is rejected because another
  orchestrator got there first, stop: that sprint is no longer yours.

### 3. Worktree and executor

- Create the branch `sprint/<id>-<slug>` and its worktree from `origin/dev`
  (the updated base branch), never from uncommitted local changes:

  ```bash
  git worktree add -b sprint/<id>-<slug> ../<repo>-<id> origin/dev
  ```

- Launch a single `sprint-executor` subagent (Sonnet) with the worktree, the
  path to the sprint file and the instruction to work only there.
- The executor implements the scope, runs the sprint verification, checks every
  acceptance criterion and makes small commits.
  It does not merge locally into the base branch.

### 4. Independent review

- When the executor finishes, launch the `sprint-reviewer` subagent with a
  clean context to compare the diff with the sprint file — bugs, regressions, scope
  creep and unmet acceptance criteria.
- If there are blockers, send the work back to the executor with the findings.
  At most `max_fix_rounds` rounds; after that, block the sprint (step 6).

### 5. PR, CI and merge

- Push the branch and open a PR against the base branch with: objective,
  changes, tests run, evidence for each acceptance criterion and risks. The PR
  title follows the conventional commit format (see `CONTRIBUTING.md`), e.g.
  `docs(sprint): ...` or `feat(sprint): ...`.
- Wait for CI (`gh pr checks --watch` or equivalent).
- If CI fails, pass the logs to the executor to fix them, counting towards
  `max_fix_rounds`. If the budget runs out, leave the PR open and block the
  sprint.
- If CI passes, there are no conflicts and `auto_merge: true`, you do the merge:
  1. On the sprint branch move the file to `done/` with
     `sprint.py finish <id> --pr <url>`, commit and push that move to the same
     PR, so the merge closes code and sprint atomically.
  2. Wait for CI to be green again on that last commit.
  3. Merge it yourself:
     `gh pr merge <url> --squash --delete-branch --match-head-commit <sha>`.
     Do not use `--auto` (not available in this repository) nor `--admin`, and
     never merge with a failed, pending or missing check. The Elixir jobs
     `skipped` count as passed only if the `changes` check of that run passed:
     that content was already green or is not tested (ADR-100).
- If `auto_merge: false`, do the same `finish` commit, leave the PR ready and
  tell the user to review it.
- Once the PR is merged: remove the worktree, update the base branch and tell
  the user with a summary of at most five lines.

### 6. Block

When something cannot continue (unresolved decision, exhausted review or CI,
unsolvable conflict, external dependency):

```bash
python3 .claude/skills/sprint/scripts/sprint.py block <id> --reason "<concrete reason>"
```

Commit the move to `blocked/` on the base branch (`chore(sprint): block <id>`),
keep the branch, worktree and PR if they exist, and tell the user the reason and
what you need from them.

## `/sprint unblock <id> [answer]`

- If the user gives the answer, record it with:

  ```bash
  python3 .claude/skills/sprint/scripts/sprint.py unblock <id> --decision "<answer>"
  ```

  The script adds it to "Decisiones ya tomadas", clears the open questions,
  validates the sprint and returns it to `queue/`.
- If the user gives no answer, show the block reason and ask them directly.
- Commit the move on the base branch (`chore(sprint): unblock <id>`) and push.
  The `sprint-goals` chain will pick it up when there is a slot.

## `/sprint retry <id>`

For technical blocks that are already resolved (CI outage, conflict fixed on
the base branch, transient failure):

```bash
python3 .claude/skills/sprint/scripts/sprint.py retry <id> --reason "<what changed>"
```

Keep the existing branch and PR to continue where it left off, not from
scratch. Commit the move (`chore(sprint): retry <id>`) and push.

## `/sprint cancel <id>`

Confirm with the user before cancelling. Then:

```bash
python3 .claude/skills/sprint/scripts/sprint.py cancel <id> --reason "<reason>"
```

Close its PR if it exists, remove the worktree if it exists, commit the move
to `cancelled/` (`chore(sprint): cancel <id>`) and push.
