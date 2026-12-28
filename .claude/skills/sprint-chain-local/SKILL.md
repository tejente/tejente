---
name: sprint-chain-local
description: Runs several queued sprints on their own, one after another, on one local branch with no push, pull request or merge; at the end it checks the whole, shows screenshots and leaves the pull request text ready for the user to decide. Use it when the user asks for an autonomous chain in local, "cadena autónoma en local", "cadena de sprints sin PR", "haz los sprints en una rama local", "sin PR ni push" or invokes /sprint-chain-local. To merge each sprint through its own pull request use sprint-goals.
---

# Sprint chain, local

One branch, one worktree, up to `max_sprints_per_chain` sprints (3; `--max-chain N` for another number). This session
is the orchestrator from start to end. Nothing leaves the machine until the user says so.

Read `.claude/skills/sprint-goals/SKILL.md` too. From it apply "Doubts", "Local tests", "Waiting" and "Close
finished cases", and the commitlint rules of "Standing rules". Its steps for push, pull request, CI, merge and one
worktree per sprint do not apply here.

## What the user decides

- **Never without their word**: push and pull request. A yes to a push alone is not a yes to the pull request.
- **A yes to the pull request covers the rest**: Auto-fix on and the merge once it is green (step 4), unless they say
  otherwise. Say so in the question.
- `auto_merge: false` does not stop the chain, because nothing is merged. Say at the end which sprints have it and what
  a person has to check: the yes to the pull request also covers them.
- Do not ask in the middle of the chain: doubts follow "Doubts". What is blocked there is blocked here.

## 1. Start

1. Look at the queue: `sprint.py status` and `sprint.py next`. The chain takes sprints by priority, not by number. If
   the user named some, check before `start` and before every `handoff` that `sprint.py next` is one of them; if it is
   not, do not run `handoff`: `sprint_goals.py close --reason "requested sprints done"` and go to step 3.
2. Create the branch and its worktree next to the repository. The user's checkout is not touched:

   ```bash
   git fetch origin
   git worktree add --no-track -b <type>/<topic> ../<repo>-<topic> origin/dev
   ```

3. From the root of that worktree, always:

   ```bash
   python3 .claude/skills/sprint-goals/scripts/sprint_goals.py start [<id>] --local [--max-chain N] --json
   python3 .claude/skills/sprint-goals/scripts/sprint_goals.py session inline
   ```

   `preflight_failed` says what to fix; do not use `--skip-preflight`. The state of the chain lives in this worktree,
   so `status`, `inspect` and `stop` are run here too. After an interruption run `resume --json`: it keeps the mode
   and the position, accepts work that is not committed yet and says what is pending. Do not start again.
4. Start the database when the first test needs it, with a folder of the session's scratchpad:

   ```bash
   .claude/skills/sprint-chain-local/scripts/local_env.sh start <scratchpad>/chain-db
   ```

   Never start Docker or OrbStack. Port 5436 is fixed in the configuration, so if something else has it, ask the user:
   do not stop it.

## 2. Each sprint

1. Commit the move to `running/`: `chore(sprint): start <id>`.
2. Launch one new `sprint-executor` with `executor_model`: worktree, sprint file, tests first, small commits, and the
   findings carried over from the previous review. Tell it not to push, and the rules of "Running commands".
3. Launch one new `sprint-reviewer` with a clean context. Its diff is `<sprint_base>..HEAD` (`inspect --json`, field
   `base_ref`), not the whole branch.
4. Blockers go back to the executor, at most `max_fix_rounds` rounds. Read the diff of the fixes yourself. If rounds run
   out, block the sprint (`sprint.py block`), commit it, `close` the chain and go to step 3.
5. In the sprint file check the criteria with their evidence and write `PR: none, not pushed` and what was not run.
   Then `sprint.py finish <id>` and commit.
6. `sprint_goals.py handoff --json`. It refuses with tracked changes or on another branch. `dispatch: true` is the next
   sprint, here.

The second and later sprints build on the earlier ones: tell the reviewer of the last sprint to look at the chain
as a whole too.

## 3. Close the chain

1. Merge `origin/dev` into the branch. Solve conflicts only when the answer is clear; otherwise ask.
2. Run the checks on the result: `mix test --stale`, format, compile with warnings as errors, credo, gettext,
   `verify_boundaries.sh` and `ddd.check_migrations`; new migrations also rolled back and applied again.
3. If a screen changed, start the app with made-up data and take screenshots: every state that changed, a phone width
   and the other language. **Look at each one before sending it**: tests do not see a broken layout. Fix what is
   wrong, take it again and send them with `SendUserFile`.
4. Write the pull request title and body in a file (English; objective, a table of the sprints, behaviour that changes,
   tests, risks, what was not run) and run commitlint on the title.
5. Report in the user's language: what is done, decisions taken on doubts, what the screenshots showed and was left as
   it is, what was not run (S3, CI, real calls to AI). Then stop and ask whether to push and open the pull request, with
   Auto-fix on and the merge once it is green.

## 4. Only when the user asks

- **Pull request**: fetch, merge `origin/dev` again if it moved, update the `PR:` lines of the sprint files, then one
  push and the pull request opened in its final state. CI costs money: never push and then `gh pr ready`.
- **Auto-fix**: right after opening it, turn on Auto-fix for that pull request (`set_monitor` of the ccd_pr tools, with
  `auto_fix` and `address_comments`). If it is not available, say so and go on. It tells of failures, conflicts and
  comments, not of a green result: wait for that with one background command with a time limit.
- **Merge**: when every check is green on the head commit and no review or comment is unread, merge without asking
  again: `gh pr merge <url> --squash --match-head-commit <sha>`. Never with a check that failed, is pending or is
  missing, and not with GitHub's auto-merge, which does not wait for checks that `dev` does not require. Then check
  that `dev` has the same content as the branch and run "Close finished cases".
- **More changes after the merge**: a new branch from `origin/dev`.

## Clean up

After the merge, or when the user drops the work: stop the app, `local_env.sh destroy`, remove the worktree only if
`git status` is clean, and delete the branch only if it is merged or the user says so. While it is only local, keep
the branch and its worktree: they are the only copy. Check that no process of yours is left.

## Running commands

For you and in every brief:

- `MIX_ENV=test` explicit in every command that touches tests: `mix do --app <app> test` without it runs in dev and
  migrates the development database. `TEJENTE_TEST_S3=off` when there is no S3.
- Light on the machine: `nice -n 15` and `ELIXIR_ERL_OPTIONS="+S 4:4"`. Independent parts may run at once if they
  share those 4 cores (`+S 2:2` each).
- Web tests in two parts: `MIX_TEST_PARTITION=1|2` with `--partitions 2`. Each part needs its database first
  (`mix do ecto.create --quiet + ecto.migrate --quiet` with the same variables).
- A run with no `Result:` line did not test anything, whatever the rest of the output says: read its log.
- `gettext.extract --merge` also fills `priv/gettext/fr`, which is a test fixture: restore it with `git checkout`.
- The app without `OPENROUTER_API_KEY`, on a free port, so that it makes no paid call.
