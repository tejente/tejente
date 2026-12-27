---
name: sprint-goals
description: Runs the sprint queue autonomously by chaining one Goal Mode session per sprint, with a chain cap, stops on blockers or human decisions and a resume watchdog. Use it when the user invokes /sprint-goals or asks for "autonomous sprints", "goal chain", "autonomous sprint mode", "continue with the next sprint" or "run the sprints on their own".
argument-hint: "[start [id] | resume [id] | status | inspect | history | stop | watchdog]"
---

# Sprint Goals

Run the sprints in `docs/sprints/` autonomously using **Goal Mode**:
one `/goal` session per sprint, chained to each other up to a cap.

- `sprint` (the other skill) plans and manages the queue.
- `sprint-goals` runs the autonomous chain.
- `sprint-chain-local` runs the chain on one local branch, with no push, pull request or merge: use it when
  the user asks for that. It shares this script (`--local`).
- Queue state lives in `docs/sprints/{queue,running,blocked,done,cancelled}/`.
- Configuration lives in `.claude/skills/sprint-goals/config.json`.
  Every value has a built-in default in `sprint_goals.py`; the file may omit or
  override any of them.
- Chain state lives in `docs/sprints/.sprint-goals-state.json` and the history in
  `docs/sprints/.sprint-goals-history.jsonl` (both git-ignored).
  Do not edit them by hand: use the script.

Arguments received: `$ARGUMENTS`

## Configuration

Read `.claude/skills/sprint-goals/config.json` (any value not set there falls
back to these defaults):

- `max_sprints_per_chain`: maximum sprints a chain links (default 3).
- `goal_token_budget`: token budget per goal session, or `null` for no limit.
- `base_branch`: base branch (default `dev`).
- `stop_on_blocked`, `stop_on_auto_merge_false`, `stop_on_empty_queue`: stop
  conditions.
- `dispatch_mode`: `inline` (default) makes the session that runs `start` the
  autonomous orchestrator of the whole chain; `goal` opens one Goal Mode
  session per sprint.
- `on_doubt`: `crux-engine` (default) or `brain-fra` settles doubts with that
  skill; `block` blocks the sprint.
- `preflight`: `allow_untracked` and untracked prefixes that only warn
  (`.claude/` by default).
- `watchdog`: `enabled`, `interval_minutes` (15), `resume_paused_goal`,
  `stale_after_minutes` (30) and `auto_schedule` (`false`: do not schedule the
  task automatically; only create it if the user asks).

## Standing rules

- Always use the deterministic script:

  ```bash
  python3 .claude/skills/sprint-goals/scripts/sprint_goals.py <command>
  ```

  and the sprint one:

  ```bash
  python3 .claude/skills/sprint/scripts/sprint.py <command>
  ```

- Never run two sprints at the same time and never claim another one while one
  is in `running/`.
- Never repeat a sprint in `running/`, `done/` or `cancelled/`.
- Never force a merge, skip CI or disable branch protections.
- Before the first commit, check that `git config --get core.hooksPath` prints
  `.githooks`; if not, run `git config core.hooksPath .githooks`. The hook runs
  the same commitlint as CI: fix the subject, never use `--no-verify`.
- Before opening every PR, run commitlint locally on the PR title (the hook only
  checks commit subjects, and CI checks the title: a title that fails there is
  not fixed by editing it, only a new push or a new run re-reads it). The
  description after the colon is all lowercase, so acronyms such as `MCP` or
  `API` are written `mcp`, `api` (rule `subject-case`):

  ```bash
  printf '%s' "<the PR title>" \
    | npx -y -p @commitlint/cli@21.3.0 -p @commitlint/config-conventional@21.3.0 commitlint
  ```

  Open the PR only when it prints no problems; paste that output as evidence.
- When a product decision is unresolved, do not invent it: see "Doubts".
- The preflight (`sprint_goals.py preflight`) is the source of truth about the
  working tree: it blocks the wrong branch, tracked changes and untracked files
  outside `preflight.untracked_warn_prefixes`; warned untracked files do not
  block. If there are local commits ahead of `origin/<base>`, the preflight
  blocks until they are pushed. If there are commits behind, the script
  fast-forwards when starting.
- Never claim something is done without pasting the output of the command that
  proves it.
- Never chain when the sprint is blocked, a human decision is missing,
  `max_fix_rounds` is exhausted, `auto_merge` is `false` or the queue has no
  eligible sprint.
- Never delete a worktree with uncommitted changes.
- Never leave a blocked background process: see "Waiting".

## Inline orchestrator mode (`dispatch_mode: inline`)

The default. Do not look for `openchamber` and do not print a `/goal` block:
this session runs every sprint of the chain.

1. After `start`, `resume` or `handoff` returns `dispatch: true`, register
   yourself with `sprint_goals.py session inline` and follow "Running a sprint
   inside a goal" with the returned `objective`.
2. Use a new `sprint-executor` and a new `sprint-reviewer` for each sprint, and
   put in the next brief the findings carried over from the previous review.
3. After a successful sprint run `handoff`; while it returns `dispatch: true`,
   continue with the next one without asking the user.
4. Stop only for the reasons in "Block and stop", `auto_merge: false` or
   `handoff` returning `dispatch: false`.

Wherever this file says "dispatch the objective in a new session", in this mode
it means "continue here".

## Doubts

With `on_doubt` set to `crux-engine` or `brain-fra`, run that skill, choose the
narrowest and most reversible option, record the doubt, the decision and why in
the sprint file (and in an ADR if it changes behaviour), continue, and list
every such decision in the final report.

`crux-engine` is kept in `.claude/skills/crux-engine/`: an unmodified copy of
version 1.0.2 of the skill library of the muse network. Update it from there; do
not edit it here. This section is the explicit request by name that it needs.
Run it once per doubt, within these limits:

- Objective: settle this doubt within what the sprint states. Hard constraints:
  the sprint, `tejente/docs/SPEC.md` and `tejente/docs/DECISIONS.md`.
- At most 3 passes. Check the code, the spec and the tests before reasoning.
- Never ask the user in the middle of a chain: where the skill would ask, take
  the narrowest and most reversible option and record it as an assumption.
- Record also the evidence, the confidence (high, medium or low) and what would
  change the decision.

Block instead, whatever `on_doubt` says, when the decision could destroy or
rewrite data irreversibly, changes authorization, permissions or another
security control beyond what the sprint states, or when the skill finds no
clear option. With `crux-engine`, no clear option means that the best one keeps
low confidence and is not cheap to undo.

## Local tests

- Run local tests with `mix test --stale` from the umbrella root (`tejente/`):
  it runs only the tests affected by the change. The first run of an app with no
  stale manifest runs all of its tests.
- It applies to the orchestrator, the executor and the reviewer: put it in every
  brief. The complete suites are left to CI.
- Say in every report that the run was `--stale`; never present it as the
  complete suite.

## Waiting

- Never wait with `pgrep -f` or `ps | grep` loops: the loop matches its own
  command line and never ends.
- Run a check in the foreground; if it takes longer than the tool allows, run it
  as a background command and wait for its notification, or wait on its exact
  PID. Every wait loop has a time limit.
- Put these rules in every executor and reviewer brief.
- Before closing a sprint, check that no process of yours is still waiting.

## Close finished cases

A case of the sprint workflow of the muse network stays in `implementacion` until its work is closed.
Run this at the start of `start` and `resume` (before the script), and after a sprint reaches `done/` on
the base branch. It also catches sprints a person merged by hand (`auto_merge: false`).

1. With the tools of the `knowledge-network-muse` server: `work search`, area `sprints`, phase
   `implementacion`, states open and in_progress.
2. For each work, `workflow case-get` of its case, then `work get` of the work of its `planificacion`
   phase: the `Sprint: SPRINT-0NN` lines of its description are the sprints of the case.
3. When every one of them is in `docs/sprints/done/` on the base branch, close the implementation work
   (`work close`, outcome `done`, the sprint ids and PRs as reason). No question is needed. Say which case
   was closed.
4. Close nothing when a sprint of the case is anywhere else, when one was cancelled or when the case has no
   `Sprint:` lines; report the last two to the user.

If the network is not reachable, say so and go on with the chain: the next run closes them.

## `/sprint-goals start [id]`

1. Preflight: repo root, clean base branch. The script itself runs the
   preflight and returns `action: preflight_failed` with blockers and the fix
   command if anything fails; show it and do not continue. If there are commits
   behind `origin/<base>`, the script updates the base branch by fast-forward.
2. Run:

   ```bash
   python3 .claude/skills/sprint-goals/scripts/sprint_goals.py start [<id>] [--max-chain N] --json
   ```

   - `--max-chain N` sets the cap only for this chain (useful for controlled
     tests without editing `config.json`).
   - If it returns `action: already_running`, report the sprint in progress and
     suggest `/sprint-goals resume <id>`; do not start another one.
   - If it returns `action: queue_empty`, report the queue state and stop.
   - If it returns `dispatch: true`, the sprint is already claimed in
     `running/` and the state is `dispatching`: dispatch the `objective` in a
     new session (see "Dispatch a goal"). The goal session commits and pushes
     the file move to `running/` as its first step
     (`chore(sprint): start <id>`).
3. Summarise for the user in a few lines: sprint claimed, chain position and
   session launched.

## `/sprint-goals resume [id]`

For a sprint already in `running/` whose goal session was paused (restart,
stalls, budget). It does not claim another one.

1. Run:

   ```bash
   python3 .claude/skills/sprint-goals/scripts/sprint_goals.py resume [<id>] [--max-chain N] --json
   ```

   The script inspects the real state (worktree, branch, commits, PR, CI),
   embeds it in the objective and sets the state to `dispatching`.
2. If `dispatch: true`, dispatch the `objective` in a new session (see
   "Dispatch a goal").
3. The resume objective requires re-reading the real state and continuing from
   the pending step (`next_step`), without starting from scratch.

## Dispatch a goal

Only with `dispatch_mode: goal`. With the `objective` text already generated (always < 4000 characters):

1. **If you have the `openchamber` tool** (action `session.create`): call it
   with `prompt: <objective>`, `goal: true`, `directory: <repo root>` and, if
   `goal_token_budget` is not `null`, `goalTokenBudget: <value>`.
2. **If not**, and the `openchamber` CLI exists:
   `openchamber session create --goal --prompt "<objective>" --directory <root>`
   (add `--goal-token-budget <value>` if configured).
3. **If you managed to create the session**: register its id immediately:

   ```bash
   python3 .claude/skills/sprint-goals/scripts/sprint_goals.py session <session-id>
   ```

   That moves the state from `dispatching` to `active` and saves
   `last_session_id`.
4. **If dispatch fails** (tool/CLI error): mark the failure and do not chain:

   ```bash
   python3 .claude/skills/sprint-goals/scripts/sprint_goals.py dispatch-failed --reason "<error>"
   ```

   The sprint stays in `running/` and the state becomes `dispatch_failed`; show
   the user the `/goal <objective>` block to launch it by hand or have them run
   `/sprint-goals resume`.
5. **If there is neither tool nor CLI**: print, under the title
   `Paste this in a new session:`, the `/goal <objective>` block and warn that
   the chain cannot advance on its own. Do not mark the session.

Do not wait for the dispatched session to finish: it runs on its own and
chains the handoff.

## `/sprint-goals status`

```bash
python3 .claude/skills/sprint-goals/scripts/sprint_goals.py status
```

Summarise: chain (position/total, state, requested stop, last session,
heartbeat), sprint in `running/`, next eligible sprints and latest history
events. Do not change anything.

## `/sprint-goals inspect [id]`

```bash
python3 .claude/skills/sprint-goals/scripts/sprint_goals.py inspect [<id>] --json
```

Without touching anything, show the real state of a sprint in `running/`:
worktree (path, exists, dirty), branch (exists, commits ahead, latest commits),
existing PR with a CI summary and the suggested next step (`next_step`). Use it
before resuming or when the user asks how it is going.

## `/sprint-goals history [--limit N]`

```bash
python3 .claude/skills/sprint-goals/scripts/sprint_goals.py history --limit 20
```

Shows the chain events: `start`, `resume`, `session`, `handoff`, `handoff_stop`,
`handoff_idempotent`, `dispatch_failed`, `stop`, `close`,
`watchdog_resume_candidate`.

## `/sprint-goals stop`

```bash
python3 .claude/skills/sprint-goals/scripts/sprint_goals.py stop
```

Stop chaining. If a goal is active, pause the session with `/goal pause` in
that session or tell the user to do it. It does not cancel or block the sprint
in progress.

## `/sprint-goals watchdog`

Meant for a scheduled task every `watchdog.interval_minutes` (15 min).
With `watchdog.auto_schedule: false` do not create it unless the user asks.

1. Run (you can add `--dry-run` to see the decision without writing history):

   ```bash
   python3 .claude/skills/sprint-goals/scripts/sprint_goals.py watchdog [--dry-run]
   ```

2. If `action: none`, do nothing (silent). The script already avoids false
   positives: it does not propose resuming when there is a stop,
   `dispatch_failed`, a recent dispatch, or a session whose heartbeat is newer
   than `stale_after_minutes`.
3. If `action: resume_candidate`:
   - Check that no goal session is working on that sprint. If you have the
     `openchamber` tool, query `session.status` (or `session.list` with
     `withStatus`) of `last_session_id`. If it is working, do nothing.
   - If there is no active session (no `last_session_id`, the session no longer
     exists, or it is unambiguously idle), run `sprint_goals.py resume` and
     dispatch its `objective` as in "Dispatch a goal".
   - If you cannot check the state with certainty, do not dispatch: avoid two
     sessions on the same sprint.

## Running a sprint inside a goal

This is what the session receiving the objective does. You act as the
orchestrator; you do not implement code yourself.

### 0. Heartbeat

At the start of **every turn** (including continuation turns), run:

```bash
python3 .claude/skills/sprint-goals/scripts/sprint_goals.py heartbeat
```

It keeps `heartbeat_at` fresh so the watchdog does not think the session is
orphaned.

### 1. Preparation and resume

- Work from the repo root on the base branch (`dev` by default).
- **Claim on the base branch:** if the sprint file was moved from `queue/` to
  `running/` without being committed (just moved by `start`, `resume` or
  `handoff`), commit and push only that move with `chore(sprint): start <id>`
  before touching the worktree. When resuming, if it is already committed, do
  not touch anything.
- Run `sprint.py status --json` and read the sprint file in `docs/sprints/running/`
  in full, including decisions, out-of-scope items and criteria.
- `git fetch origin` and update the base branch by fast-forward only (if there
  are local commits ahead of `origin/<base>`, do not rewrite: warn that a push
  is missing); `git status --short` must have no tracked changes.
- If the objective is a resume one (or you receive a continuation turn), start
  from the "Observed state" block of the objective and run
  `sprint_goals.py inspect --json` to confirm it. Inspect branch
  `sprint/<id>-<slug>`, worktree `../<repo>-<id>`, existing PR
  (`gh pr list --head ...`), last commit and verification. Continue at
  `next_step` without starting from scratch or claiming another sprint.
- If the branch exists but the worktree does not, recreate it attached to the
  branch: `git worktree add ../<repo>-<id> sprint/<id>-<slug>`.
- If the worktree has uncommitted changes, keep them and continue from there.

### 2. Worktree and executor

- If neither the branch nor the worktree exists, create them from
  `origin/<base>`:

  ```bash
  git worktree add -b sprint/<id>-<slug> ../<repo>-<id> origin/<base>
  ```

- Launch a single `sprint-executor` subagent with the model from the
  frontmatter `executor_model` (usually `sonnet`), giving it the worktree, the
  sprint path and the instruction to work only there. When resuming, give it
  the "Observed state" block and what is still pending; it must not redo what
  is already committed.
- The executor implements, verifies, checks every criterion with evidence and
  makes small commits. It does not merge or open a PR.

### 3. Independent review

- When it finishes, launch `sprint-reviewer` with a clean context to compare the
  diff with the sprint file — bugs, regressions, scope creep and unmet criteria.
- If there are blockers, send the work back to the executor with the findings.
  At most `max_fix_rounds` rounds; after that, block the sprint.

### 4. PR, CI and merge

- If an open PR already exists for the branch, do not open another one: follow
  its state.
- If not, push the branch and open the PR against the base branch with:
  objective, changes, tests run, evidence for each criterion and risks. The PR
  title follows the conventional commit format (see `CONTRIBUTING.md`), e.g.
  `docs(sprint): ...` or `feat(sprint): ...`.
- Wait for CI **inside the turn** (`gh pr checks --watch` or short polling);
  never leave it in a long background shell.
- If CI fails, pass the logs to the executor to fix, counting towards
  `max_fix_rounds`. If the budget runs out, block the sprint.
- Merge it yourself: do not count on the `automerge` job of the CI, which is
  skipped unless the PR author is the repository `OWNER`.
- If CI passes and `auto_merge: true`:
  1. In the sprint worktree move the file to `done/`:
     `sprint.py finish <id> --pr <url>` and commit/push that move in the same
     PR.
  2. Wait for CI to be green again.
  3. Merge it yourself:
     `gh pr merge <url> --squash --delete-branch --match-head-commit <sha>`.
     Do not use `--auto` (not available in this repository) nor `--admin`, and
     never merge with a failed, pending or missing check. The Elixir jobs
     `skipped` count as passed only if the `changes` check of that run passed:
     that content was already green or is not tested (ADR-100).
  4. Check that the PR is merged (`gh pr view <url> --json state,mergeCommit`).
  5. Remove the worktree (only if it is clean; if it has uncommitted changes,
     do not delete it), then delete the sprint branch locally
     (`git branch -D <branch>`; `--delete-branch` fails while the worktree
     holds it) and on the remote if it is still there
     (`git push origin --delete <branch>`). Check with `git branch` and
     `git ls-remote --heads origin` that both are gone.
  6. Update the base branch by fast-forward and check that the sprint is in
     `docs/sprints/done/` on the base branch.
  7. Run "Close finished cases".
- If `auto_merge: false`: move the sprint to `done/` on the sprint branch and
  commit/push in the PR, leave the PR open and green, close the chain with
  `sprint_goals.py close --reason "auto_merge_false: PR <url> ready for human review"`
  and finish by telling the user. Do not merge it.
- Always paste the evidence: output of `gh pr view ...` and of
  `sprint.py status` showing the sprint in `done/`.

### 5. Handoff

Only after full success and with the evidence already pasted:

```bash
python3 .claude/skills/sprint-goals/scripts/sprint_goals.py handoff --json
```

- If `dispatch: true`: dispatch the `objective` in a new session (see
  "Dispatch a goal"), register its id and finish with a brief summary of the
  chain.
- If `dispatch: false`: report the reason and the summary; do not chain.
  Reasons: `max_sprints_per_chain_reached`, `queue_empty`, `stop_requested`,
  `handoff_already_done`.
- If the script fails with `reason: sprint_not_done` (exit code 1), the current
  sprint is not in `done/`: do not chain; finish or block as appropriate.
- `handoff` is idempotent: if it is repeated after a successful handoff and the
  next session is not registered yet, it returns the same result; if it is
  already registered, it returns `handoff_already_done` without claiming another
  sprint.

### 6. Block and stop

When it cannot continue (unresolved decision, exhausted review or CI,
unsolvable conflict, external dependency):

```bash
python3 .claude/skills/sprint/scripts/sprint.py block <id> --reason "<concrete reason>"
```

Commit the move to `blocked/` on the base branch
(`chore(sprint): block <id>`), push, keep branch, worktree and PR, and close the
chain:

```bash
python3 .claude/skills/sprint-goals/scripts/sprint_goals.py close --reason "blocked: <reason>"
```

Finish with the reason and the concrete question the user needs to answer.

## Evidence for the Goal reviewer

The Goal reviewer only accepts what is in the conversation: tool results,
outputs and files. Therefore:

- Every acceptance criterion is closed with its command and its output.
- The final state is proven with `gh pr view` and `sprint.py status`.
- A continuation turn starts by re-reading the state (and the heartbeat) before
  touching anything.
- If something could not be completed, say so clearly and block/stop; do not
  dress it up.
