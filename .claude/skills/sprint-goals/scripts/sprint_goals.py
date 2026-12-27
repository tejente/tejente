#!/usr/bin/env python3
"""Deterministic orchestration of the sprint goal chain.

Reuses the state managed by sprint.py (docs/sprints/*/*.md) and adds what the
autonomous chain needs: configuration, preflight, resume inspection, chain
state, the (/goal) objective text, idempotent handoff, heartbeat, conservative
watchdog and event history.

Usage:
    sprint_goals.py config [--json]
    sprint_goals.py preflight [--local] [--json]
    sprint_goals.py inspect [SPRINT-ID] [--json]
    sprint_goals.py start [SPRINT-ID] [--local] [--dry-run] [--max-chain N] [--skip-preflight] [--json]
    sprint_goals.py resume [SPRINT-ID] [--local] [--max-chain N] [--skip-preflight] [--json]
    sprint_goals.py handoff [--json]
    sprint_goals.py session SESSION-ID [--json]
    sprint_goals.py heartbeat [--json]
    sprint_goals.py dispatch-failed --reason "..." [--json]
    sprint_goals.py status [--json]
    sprint_goals.py history [--limit N] [--json]
    sprint_goals.py stop [--json]
    sprint_goals.py close --reason "..." [--json]
    sprint_goals.py watchdog [--dry-run] [--json]

`--local` (skill sprint-chain-local) runs the whole chain on the current branch of a
linked worktree, with no push, pull request or merge. The mode is kept in the state, so
handoff, inspect and watchdog follow it.
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import shutil
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
SKILL_DIR = HERE.parent
DEFAULT_CONFIG = {
    "max_sprints_per_chain": 3,
    "goal_token_budget": None,
    "base_branch": "dev",
    "stop_on_blocked": True,
    "stop_on_auto_merge_false": True,
    "stop_on_empty_queue": True,
    "preflight": {
        "allow_untracked": False,
        "untracked_warn_prefixes": [".claude/"],
    },
    "watchdog": {
        "enabled": True,
        "interval_minutes": 15,
        "resume_paused_goal": True,
        "stale_after_minutes": 30,
        "auto_schedule": False,
    },
}


def locate_root() -> Path:
    here = Path.cwd().resolve()
    for candidate in [here, *here.parents]:
        if (candidate / ".git").exists() or (candidate / "docs" / "sprints").is_dir():
            return candidate
    return here


ROOT = locate_root()
STATE_PATH = ROOT / "docs" / "sprints" / ".sprint-goals-state.json"
HISTORY_PATH = ROOT / "docs" / "sprints" / ".sprint-goals-history.jsonl"


def now_iso() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")


def parse_iso(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(value)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed


def minutes_since(value: str | None) -> float | None:
    parsed = parse_iso(value)
    if parsed is None:
        return None
    return (datetime.now(timezone.utc) - parsed).total_seconds() / 60.0


def load_sprint_module():
    """Loads sprint.py from the current repo (or the sibling of this skill)."""
    candidates = [
        ROOT / ".claude" / "skills" / "sprint" / "scripts" / "sprint.py",
        HERE.parent / "sprint" / "scripts" / "sprint.py",
    ]
    path = next((p for p in candidates if p.exists()), None)
    if path is None:
        sys.exit("Cannot find sprint.py; is the sprint skill installed?")
    spec = importlib.util.spec_from_file_location("sprint_queue", path)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


def load_config() -> dict:
    config = json.loads(json.dumps(DEFAULT_CONFIG))
    path = SKILL_DIR / "config.json"
    if path.exists():
        try:
            user = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as exc:
            sys.exit(f"invalid config.json: {exc}")
        for key, value in user.items():
            if isinstance(value, dict) and isinstance(config.get(key), dict):
                config[key].update(value)
            else:
                config[key] = value
    return config


def load_state() -> dict | None:
    if not STATE_PATH.exists():
        return None
    try:
        return json.loads(STATE_PATH.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        return None


def save_state(state: dict | None) -> None:
    if state is None:
        if STATE_PATH.exists():
            STATE_PATH.unlink()
        return
    STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
    STATE_PATH.write_text(
        json.dumps(state, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )


def log_event(event: str, state: dict | None = None, **fields) -> None:
    entry = {"ts": now_iso(), "event": event}
    if state:
        entry.update(
            {
                "chain_id": state.get("chain_id"),
                "position": state.get("position"),
                "total": state.get("total"),
                "sprint_id": state.get("sprint_id"),
            }
        )
    entry.update({k: v for k, v in fields.items() if v is not None})
    try:
        HISTORY_PATH.parent.mkdir(parents=True, exist_ok=True)
        with HISTORY_PATH.open("a", encoding="utf-8") as handle:
            handle.write(json.dumps(entry, ensure_ascii=False) + "\n")
    except OSError:
        pass


def read_history(limit: int = 10) -> list[dict]:
    if not HISTORY_PATH.exists():
        return []
    events = []
    try:
        for line in HISTORY_PATH.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            try:
                events.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    except OSError:
        return []
    return events[-limit:] if limit > 0 else events


def run(
    cmd: list[str], cwd: Path | str | None = None, timeout: int = 20
) -> tuple[int, str, str]:
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(cwd or ROOT),
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        return proc.returncode, proc.stdout.strip(), proc.stderr.strip()
    except (OSError, subprocess.TimeoutExpired) as exc:
        return 1, "", str(exc)


def git(args: list[str], cwd: Path | str | None = None) -> tuple[int, str, str]:
    return run(["git", *args], cwd=cwd)


def is_local(state: dict | None) -> bool:
    return bool(state) and state.get("mode") == "local"


def current_branch() -> str:
    return git(["rev-parse", "--abbrev-ref", "HEAD"])[1]


def head_sha() -> str | None:
    rc, out, _ = git(["rev-parse", "HEAD"])
    return out if rc == 0 else None


def tracked_changes() -> list[str]:
    _, out, _ = git(["status", "--porcelain=v1", "--untracked-files=no"])
    return out.splitlines()


def local_fields() -> dict:
    """What a local chain keeps of each sprint: its branch and where the sprint begins."""
    return {"mode": "local", "branch": current_branch(), "sprint_base": head_sha()}


def new_state(
    config: dict,
    sprint_id: str,
    position: int = 1,
    total: int | None = None,
    local: bool = False,
) -> dict:
    stamp = now_iso()
    return {
        **(local_fields() if local else {}),
        "chain_id": uuid.uuid4().hex[:12],
        "total": int(total if total is not None else config.get("max_sprints_per_chain", 3)),
        "position": position,
        "sprint_id": sprint_id,
        "status": "dispatching",
        "stop_requested": False,
        "stop_reason": None,
        "last_session_id": None,
        "heartbeat_at": None,
        "last_handoff": None,
        "started_at": stamp,
        "updated_at": stamp,
    }


def compute_preflight(config: dict, local: bool = False, resume: bool = False) -> dict:
    base = config.get("base_branch", "dev")
    result: dict = {
        "ok": True,
        "branch": None,
        "base_branch": base,
        "ahead": 0,
        "behind": 0,
        "needs_fast_forward": False,
        "blockers": [],
        "warnings": [],
        "untracked": [],
    }
    rc, out, err = git(["rev-parse", "--is-inside-work-tree"])
    if rc != 0:
        result["warnings"].append(
            {"code": "not_a_git_repo", "detail": err or out or "not a git repo"}
        )
        return result

    _, branch, _ = git(["rev-parse", "--abbrev-ref", "HEAD"])
    result["branch"] = branch
    if local:
        result["blockers"].extend(local_blockers(branch, base))
    elif branch != base:
        result["blockers"].append(
            {
                "code": "wrong_branch",
                "detail": f"current branch {branch}, expected {base}",
                "fix": f"git checkout {base}",
            }
        )

    _, tracked, _ = git(["status", "--porcelain=v1", "--untracked-files=no"])
    if tracked and local and resume:
        # the sprint is written in this same worktree: a paused one may be half way
        result["warnings"].append({"code": "dirty_tracked", "detail": tracked.splitlines()})
    elif tracked:
        result["blockers"].append(
            {
                "code": "dirty_tracked",
                "detail": tracked.splitlines(),
                "fix": "commit or stash the tracked changes before starting the chain",
            }
        )

    _, untracked_raw, _ = git(["ls-files", "--others", "--exclude-standard"])
    untracked = [line for line in untracked_raw.splitlines() if line.strip()]
    result["untracked"] = untracked
    if untracked:
        preflight_cfg = config.get("preflight", {})
        warn_prefixes = tuple(preflight_cfg.get("untracked_warn_prefixes", [".claude/"]))
        warn = [item for item in untracked if item.startswith(warn_prefixes)]
        hard = [item for item in untracked if not item.startswith(warn_prefixes)]
        if preflight_cfg.get("allow_untracked", False) or (local and resume):
            warn.extend(hard)
            hard = []
        if warn:
            result["warnings"].append({"code": "untracked", "files": warn})
        if hard:
            result["blockers"].append(
                {
                    "code": "untracked_files",
                    "detail": hard,
                    "fix": "add them to .gitignore, commit them or move them",
                }
            )

    rc, _, _ = git(["rev-parse", "--verify", f"origin/{base}"])
    if rc != 0:
        result["warnings"].append(
            {"code": "no_origin_base", "detail": f"origin/{base} does not exist"}
        )
    else:
        rc, counts, _ = git(
            ["rev-list", "--left-right", "--count", f"origin/{base}...HEAD"]
        )
        if rc == 0 and len(counts.split()) == 2:
            behind, ahead = (int(part) for part in counts.split())
            result["behind"] = behind
            result["ahead"] = ahead
            if ahead > 0 and not local:
                result["blockers"].append(
                    {
                        "code": "local_ahead",
                        "detail": f"{ahead} local commits not pushed to {base}",
                        "fix": f"git push origin {base}",
                    }
                )
            if behind > 0 and local:
                result["warnings"].append(
                    {
                        "code": "base_moved",
                        "detail": f"{behind} new commits in origin/{base}: merge them at the end of the chain",
                    }
                )
            elif behind > 0:
                result["needs_fast_forward"] = True
    result["ok"] = not result["blockers"]
    return result


def local_blockers(branch: str, base: str) -> list[dict]:
    """A local chain needs a branch of its own, in a worktree of its own."""
    blockers = []
    if branch in (base, "main", "master", "HEAD"):
        blockers.append(
            {
                "code": "no_chain_branch",
                "detail": f"current branch {branch}: a local chain never commits on it",
                "fix": f"git worktree add --no-track -b <branch> <path> origin/{base}",
            }
        )
    _, git_dir, _ = git(["rev-parse", "--path-format=absolute", "--git-dir"])
    _, common_dir, _ = git(["rev-parse", "--path-format=absolute", "--git-common-dir"])
    if git_dir == common_dir:
        blockers.append(
            {
                "code": "main_checkout",
                "detail": "this is the main checkout, not a linked worktree",
                "fix": f"git worktree add --no-track -b <branch> <path> origin/{base}",
            }
        )
    return blockers


def fast_forward_base(config: dict) -> tuple[bool, str]:
    base = config.get("base_branch", "dev")
    rc, out, err = git(["merge", "--ff-only", f"origin/{base}"])
    if rc != 0:
        return False, (
            f"could not fast-forward {base}: {err or out}; "
            f"fix it by hand (git pull --ff-only) before continuing"
        )
    return True, out or f"{base} is up to date"


def preflight_gate(
    args, config: dict, local: bool = False, resume: bool = False
) -> dict | None:
    """Returns the preflight result only if it blocks; otherwise None."""
    if getattr(args, "skip_preflight", False):
        return None
    pf = compute_preflight(config, local, resume)
    if not pf["ok"]:
        return pf
    if pf.get("needs_fast_forward"):
        ok, detail = fast_forward_base(config)
        if not ok:
            pf = dict(pf)
            pf["ok"] = False
            pf["blockers"] = list(pf["blockers"]) + [
                {"code": "fast_forward_failed", "detail": detail, "fix": "git pull --ff-only"}
            ]
            return pf
        pf["warnings"] = list(pf["warnings"]) + [
            {"code": "fast_forwarded", "detail": detail}
        ]
    return None


def summarize_checks(rollup: list) -> str:
    if not rollup:
        return "unknown"
    failed = False
    pending = False
    for check in rollup:
        if not isinstance(check, dict):
            continue
        state = str(
            check.get("conclusion") or check.get("status") or check.get("state") or ""
        ).upper()
        if state in ("FAILURE", "ERROR", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED"):
            failed = True
        elif state in ("PENDING", "QUEUED", "IN_PROGRESS", "EXPECTED", "WAITING"):
            pending = True
    if failed:
        return "failure"
    if pending:
        return "pending"
    return "success"


def inspect_local(sprint, config: dict, state: dict) -> dict:
    """The sprint of a local chain: this worktree, and only the commits since it began."""
    summary = sprint.summary()
    base = state.get("sprint_base") or f"origin/{config.get('base_branch', 'dev')}"
    dirty = tracked_changes()
    _, count, _ = git(["rev-list", "--count", f"{base}..HEAD"])
    _, log_out, _ = git(["log", "--oneline", "-5", f"{base}..HEAD"])
    commits = int(count) if count.isdigit() else 0
    # the first commit is only the move of the sprint file to running/
    if dirty:
        next_step = "continue_with_uncommitted_changes"
    elif commits > 1:
        next_step = "review_and_finish"
    else:
        next_step = "implement"
    return {
        "mode": "local",
        "sprint": summary,
        "branch": state.get("branch"),
        "base_branch": config.get("base_branch", "dev"),
        "base_ref": base,
        "worktree_path": str(ROOT),
        "worktree_exists": True,
        "worktree_dirty": dirty,
        "branch_exists": True,
        "commits_ahead": commits,
        "recent_commits": log_out.splitlines(),
        "pr": None,
        "pr_error": None,
        "next_step": next_step,
    }


def inspect_sprint(sp, sprint, config: dict, state: dict | None = None) -> dict:
    if is_local(state) and state.get("sprint_id") == sprint.id:
        return inspect_local(sprint, config, state)
    summary = sprint.summary()
    base = config.get("base_branch") or summary.get("base_branch", "dev")
    branch = summary["branch"]
    result: dict = {
        "sprint": summary,
        "branch": branch,
        "base_branch": base,
        "base_ref": f"origin/{base}",
        "worktree_path": None,
        "worktree_exists": False,
        "worktree_dirty": [],
        "branch_exists": False,
        "commits_ahead": 0,
        "recent_commits": [],
        "pr": None,
        "pr_error": None,
        "next_step": "implement",
    }
    rc, out, err = git(["rev-parse", "--is-inside-work-tree"])
    if rc != 0:
        result["warning"] = err or out or "not a git repo"
        return result

    rc, _, _ = git(["rev-parse", "--verify", f"refs/heads/{branch}"])
    branch_exists = rc == 0
    result["branch_exists"] = branch_exists

    wt = ROOT.parent / f"{ROOT.name}-{sprint.id}"
    if not wt.exists():
        for candidate in ROOT.parent.glob(f"{ROOT.name}-*"):
            if not candidate.is_dir() or not (candidate / ".git").exists():
                continue
            rc2, branch2, _ = git(["rev-parse", "--abbrev-ref", "HEAD"], cwd=candidate)
            if rc2 == 0 and branch2 == branch:
                wt = candidate
                break
    wt_exists = wt.exists() and (wt / ".git").exists()
    result["worktree_path"] = str(wt) if wt_exists else None
    result["worktree_exists"] = wt_exists
    if wt_exists:
        _, dirty, _ = git(["status", "--porcelain"], cwd=wt)
        result["worktree_dirty"] = [line for line in dirty.splitlines() if line.strip()]

    base_ref = f"origin/{base}"
    rc, _, _ = git(["rev-parse", "--verify", base_ref])
    if rc != 0:
        base_ref = base
    result["base_ref"] = base_ref
    if branch_exists:
        rc, count, _ = git(["rev-list", "--count", f"{base_ref}..{branch}"])
        if rc == 0 and count.isdigit():
            result["commits_ahead"] = int(count)
        rc, log_out, _ = git(["log", "--oneline", "-5", f"{base_ref}..{branch}"])
        if rc == 0 and log_out:
            result["recent_commits"] = log_out.splitlines()

    if shutil.which("gh"):
        rc, pr_out, pr_err = run(
            [
                "gh",
                "pr",
                "list",
                "--head",
                branch,
                "--state",
                "all",
                "--json",
                "number,state,url,mergeStateStatus,isDraft,statusCheckRollup",
            ]
        )
        if rc == 0:
            try:
                prs = json.loads(pr_out or "[]")
                if prs:
                    raw = prs[0]
                    rollup = raw.pop("statusCheckRollup", None) or []
                    raw["ci"] = summarize_checks(rollup)
                    result["pr"] = raw
            except json.JSONDecodeError:
                result["pr_error"] = "unparseable gh output"
        else:
            result["pr_error"] = pr_err or "gh pr list failed"
    else:
        result["pr_error"] = "gh is not installed"

    pr = result["pr"]
    if pr and pr.get("state") == "MERGED":
        result["next_step"] = "move_to_done_and_clean_up"
    elif wt_exists and result["worktree_dirty"]:
        result["next_step"] = "continue_with_uncommitted_changes"
    elif pr and pr.get("state") == "OPEN":
        ci = pr.get("ci")
        if ci == "failure":
            result["next_step"] = "fix_ci"
        elif ci == "pending":
            result["next_step"] = "wait_for_ci"
        elif str(pr.get("mergeStateStatus", "")).upper() in ("CLEAN", "HAS_HOOKS"):
            result["next_step"] = "merge"
        else:
            result["next_step"] = "review_pr"
    elif pr and pr.get("state") == "CLOSED":
        result["next_step"] = "open_new_pr_or_block"
    elif branch_exists and not wt_exists:
        result["next_step"] = "recreate_worktree_and_continue"
    elif branch_exists and result["commits_ahead"] > 0:
        result["next_step"] = "review_and_open_pr"
    elif wt_exists:
        result["next_step"] = "implement_in_existing_worktree"
    else:
        result["next_step"] = "implement"
    return result


def inspection_block(inspection: dict | None) -> str:
    if not inspection or not inspection.get("sprint"):
        return ""
    pr = inspection.get("pr")
    if pr:
        pr_text = (
            f"#{pr.get('number')} {pr.get('state')} "
            f"(CI: {pr.get('ci', 'unknown')}) {pr.get('url', '')}"
        ).strip()
    else:
        pr_text = "none"
        if inspection.get("pr_error"):
            pr_text += f" (could not query: {inspection['pr_error']})"
    wt = inspection.get("worktree_path") or "(does not exist)"
    dirty = inspection.get("worktree_dirty") or []
    wt_state = (
        "exists, with uncommitted changes" if inspection.get("worktree_exists") and dirty
        else "exists, clean" if inspection.get("worktree_exists")
        else "does not exist"
    )
    branch_state = (
        f"exists, {inspection.get('commits_ahead', 0)} commits ahead of {inspection.get('base_ref')}"
        if inspection.get("branch_exists")
        else "does not exist"
    )
    commits = inspection.get("recent_commits") or []
    commit_lines = "".join(f"\n  - {line}" for line in commits[:5])
    return f"""
Observed state (verify it yourself before acting):
- Worktree: {wt} — {wt_state}{(' (' + '; '.join(dirty[:5]) + ')') if dirty else ''}
- Branch {inspection.get('branch')}: {branch_state}{commit_lines}
- PR: {pr_text}
- Suggested next step: {inspection.get('next_step')}
"""


def build_local_objective(
    sprint: dict,
    position: int,
    total: int,
    resume: bool,
    inspection: dict | None,
    state: dict,
) -> str:
    start_line = (
        "Resume: inspect the real state and continue from the pending step without starting over."
        if resume
        else "Start now: commit the move of the sprint file to running/ and run the sprint."
    )
    return f"""You are the autonomous orchestrator of {sprint['id']} — "{sprint['title']}".
Local chain: sprint {position} of {total} ({max(0, total - position)} left after this one).
Read and follow .claude/skills/sprint-chain-local/SKILL.md. The sprint is already claimed in {sprint['path']}; every commit goes to {state.get('branch')}, in this worktree. The sprint begins at {state.get('sprint_base')}: review the diff from there.
{start_line}
{inspection_block(inspection)}
Definition of done (paste the evidence in the conversation):
- Every acceptance criterion with its command and output, and an independent review with no blockers.
- Sprint file in docs/sprints/done/ (`sprint.py finish {sprint['id']}`), committed; no tracked changes left.

Then run `sprint_goals.py handoff`. With "dispatch": true, continue here with the next sprint; with false, finish the chain as the skill says.

Stop only when the sprint is blocked (a human decision is missing, or max_fix_rounds is exhausted). `auto_merge: false` does not stop a local chain: nothing is merged.

Rules: no push, no pull request, no merge into another branch until the user asks for it; one sprint at a time; no invented decisions; no claim without output."""


def build_objective(
    sprint: dict,
    position: int,
    total: int,
    base_branch: str,
    resume: bool = False,
    inspection: dict | None = None,
    state: dict | None = None,
) -> str:
    if is_local(state):
        return build_local_objective(sprint, position, total, resume, inspection, state)
    remaining_after = max(0, total - position)
    start_line = (
        "Resume: a previous goal was paused (restart, stall or budget). "
        "Inspect the real state and continue from the pending step without starting over. "
        "Call `sprint_goals.py heartbeat` at the start of every turn."
        if resume
        else "Start now: call `sprint_goals.py heartbeat` at the start of every turn, "
        "prepare the worktree and run the sprint as described in the skill."
    )
    return f"""You are the autonomous orchestrator of {sprint['id']} — "{sprint['title']}".
sprint-goals chain: sprint {position} of {total} ({remaining_after} left after this one).
Read and follow .claude/skills/sprint-goals/SKILL.md. The sprint is already claimed in {sprint['path']}; base branch: {base_branch}; sprint branch: {sprint['branch']}.
{start_line}
{inspection_block(inspection)}
Definition of done (require and paste evidence in the conversation):
- PR merged into {base_branch}: output of `gh pr view <url> --json state,mergeCommit` with state MERGED.
- Sprint file in docs/sprints/done/ with --pr and --merge-commit (moved with `sprint.py finish` inside the PR).
- Worktree removed and base branch updated; `sprint.py status` shows it in done/.

When finished successfully: run
  python3 .claude/skills/sprint-goals/scripts/sprint_goals.py handoff
and if it returns "dispatch": true, dispatch the next goal as explained in the skill.
If handoff returns "reason": "sprint_not_done", do not continue: the current sprint still has to be closed or blocked.
If handoff returns "dispatch": false, do not chain: report the reason.

Stops (do not chain; warn with the exact reason and what the user needs to do):
- A human decision is missing or the sprint is blocked: `sprint.py block <id> --reason ...`, commit and push on {base_branch}.
- max_fix_rounds is exhausted or CI does not turn green: block the sprint.
- auto_merge is false: leave the PR open and green and stop.
- No eligible sprints remain: stop and show the queue state.

Rules: one sprint at a time; do not skip blocks or invent decisions; no claim without output; if you receive a continuation turn, re-read the state (running/, branch, worktree, PR) and continue where it left off without repeating work. Never delete a worktree with uncommitted changes."""


def claim_specific(sp, sprint, branch: str | None = None) -> None:
    chosen = sp.move(sprint, "running")
    sp.append_log(chosen, f"Start: {sp.now_iso()}")
    sp.append_log(chosen, f"Branch: {branch or chosen.summary()['branch']}")
    chosen.save()


def preflight_payload(pf: dict) -> dict:
    return {
        "action": "preflight_failed",
        "dispatch": False,
        "preflight": pf,
    }


def print_or_json(payload: dict, as_json: bool, fallback_text: str = "") -> None:
    if as_json:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        if fallback_text:
            print(fallback_text)
        else:
            print(json.dumps(payload, ensure_ascii=False, indent=2))


def cmd_config(args) -> None:
    print(json.dumps(load_config(), ensure_ascii=False, indent=2))


def cmd_preflight(args) -> None:
    config = load_config()
    pf = compute_preflight(config, args.local)
    if args.json:
        print(json.dumps(pf, ensure_ascii=False, indent=2))
        return
    print(f"Branch: {pf['branch']} (base {pf['base_branch']}); ahead={pf['ahead']} behind={pf['behind']}")
    if pf["ok"]:
        print("Preflight OK")
    else:
        print("Preflight BLOCKED:")
        for blocker in pf["blockers"]:
            print(f"  - {blocker['code']}: {blocker.get('detail')} → {blocker.get('fix')}")
    for warning in pf["warnings"]:
        print(f"  warning {warning['code']}: {warning.get('detail') or warning.get('files')}")


def cmd_inspect(args) -> None:
    config = load_config()
    sp = load_sprint_module()
    if args.id:
        target = sp.find(args.id)
    else:
        running = [s for s in sp.load_all() if s.state == "running"]
        if not running:
            result = {"error": "no_running_sprint"}
            print(json.dumps(result, ensure_ascii=False, indent=2))
            return
        target = running[0]
    result = inspect_sprint(sp, target, config, load_state())
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    print(f"Sprint {target.id} ({target.state}/)")
    print(inspection_block(result).strip())


def cmd_start(args) -> None:
    config = load_config()
    if args.max_chain is not None and args.max_chain < 1:
        sys.exit("--max-chain must be >= 1")

    sp = load_sprint_module()
    sprints = sp.load_all()
    running = [s for s in sprints if s.state == "running"]
    if running:
        result = {"action": "already_running", "running": running[0].summary()}
        print_or_json(result, args.json)
        return

    blocked = preflight_gate(args, config, args.local)
    if blocked:
        print_or_json(preflight_payload(blocked), args.json)
        return

    if args.id:
        target = sp.find(args.id)
        if target.state != "queue":
            sys.exit(
                f"{args.id} is in {target.state}/; start only claims from queue/."
            )
        errors = sp.validate(target)
        if errors:
            sys.exit(f"{args.id} is not valid:\n  - " + "\n  - ".join(errors))
        done_ids = {s.id for s in sprints if s.state == "done"}
        missing = [
            dep
            for dep in (target.data.get("depends_on") or [])
            if dep not in done_ids
        ]
        if missing:
            sys.exit(
                f"{args.id} depends on {', '.join(missing)}, which are not in done/."
            )
        chosen = target
    else:
        ready = sp.eligible(sprints)
        if not ready:
            result = {"action": "queue_empty", "claimed": None, "dispatch": False}
            print_or_json(result, args.json, "No eligible sprints in queue/.")
            return
        chosen = ready[0]

    summary = chosen.summary()
    total = int(
        args.max_chain
        if args.max_chain is not None
        else config.get("max_sprints_per_chain", 3)
    )
    base_branch = config.get("base_branch") or summary.get("base_branch", "dev")
    state = new_state(config, summary["id"], position=1, total=total, local=args.local)
    if args.dry_run:
        inspection = inspect_sprint(sp, chosen, config, state)
        objective = build_objective(
            summary, 1, total, base_branch, inspection=inspection, state=state
        )
        result = {
            "action": "dry_run",
            "dispatch": False,
            "sprint": summary,
            "position": 1,
            "total": total,
            "remaining_after": max(0, total - 1),
            "objective": objective,
        }
    else:
        claim_specific(sp, chosen, state.get("branch"))
        summary = chosen.summary()
        save_state(state)
        log_event("start", state, total=total, mode=state.get("mode"))
        inspection = inspect_sprint(sp, chosen, config, state)
        objective = build_objective(
            summary, 1, total, base_branch, inspection=inspection, state=state
        )
        result = {
            "action": "start",
            "dispatch": True,
            "chain_id": state["chain_id"],
            "sprint": summary,
            "position": 1,
            "total": total,
            "remaining_after": max(0, total - 1),
            "objective": objective,
        }
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(result["objective"])


def cmd_resume(args) -> None:
    config = load_config()
    if args.max_chain is not None and args.max_chain < 1:
        sys.exit("--max-chain must be >= 1")
    local = args.local or is_local(load_state())
    blocked = preflight_gate(args, config, local, resume=True)
    if blocked:
        print_or_json(preflight_payload(blocked), args.json)
        return

    sp = load_sprint_module()
    running = [s for s in sp.load_all() if s.state == "running"]
    if not running:
        result = {"action": "no_running_sprint", "dispatch": False}
        print_or_json(result, args.json, "No sprint in running/ to resume.")
        return
    target = running[0]
    if args.id and args.id != target.id:
        sys.exit(
            f"running/ has {target.id}, not {args.id}; refusing to resume another sprint."
        )
    state = load_state()
    if not state or state.get("sprint_id") != target.id:
        state = new_state(
            config,
            target.id,
            position=1,
            total=args.max_chain if args.max_chain is not None else None,
            local=local,
        )
    else:
        state["stop_requested"] = False
        state["stop_reason"] = None
        state["status"] = "dispatching"
        state["last_session_id"] = None
        state["heartbeat_at"] = None
        state["last_handoff"] = None
        if args.max_chain is not None:
            state["total"] = int(args.max_chain)
    state["updated_at"] = now_iso()
    save_state(state)
    log_event("resume", state, total=state["total"])
    summary = target.summary()
    base_branch = config.get("base_branch") or summary.get("base_branch", "dev")
    inspection = inspect_sprint(sp, target, config, state)
    objective = build_objective(
        summary,
        int(state["position"]),
        int(state["total"]),
        base_branch,
        resume=True,
        inspection=inspection,
        state=state,
    )
    result = {
        "action": "resume",
        "dispatch": True,
        "chain_id": state["chain_id"],
        "sprint": summary,
        "position": state["position"],
        "total": state["total"],
        "remaining_after": max(0, int(state["total"]) - int(state["position"])),
        "last_session_id": state.get("last_session_id"),
        "inspection": inspection,
        "objective": objective,
    }
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(result["objective"])


def cmd_handoff(args) -> None:
    config = load_config()
    sp = load_sprint_module()
    state = load_state()
    if not state:
        print(json.dumps({"dispatch": False, "reason": "no_state"}, ensure_ascii=False, indent=2))
        return

    sprints = sp.load_all()
    current_id = state.get("sprint_id")
    current = next((s for s in sprints if s.id == current_id), None)
    current_state = current.state if current else None

    if current_state != "done":
        last = state.get("last_handoff")
        if last and last.get("sprint_id") != current_id:
            previous = next((s for s in sprints if s.id == last.get("sprint_id")), None)
            if previous and previous.state == "done":
                if not state.get("last_session_id"):
                    result = last.get("result") or {
                        "dispatch": False,
                        "reason": "handoff_already_done",
                    }
                    log_event("handoff_idempotent", state, sprint_id=current_id)
                    print(json.dumps(result, ensure_ascii=False, indent=2))
                    return
                result = {
                    "dispatch": False,
                    "reason": "handoff_already_done",
                    "sprint_id": current_id,
                    "last_session_id": state.get("last_session_id"),
                }
                log_event("handoff_idempotent", state, sprint_id=current_id)
                print(json.dumps(result, ensure_ascii=False, indent=2))
                return
        result = {
            "dispatch": False,
            "reason": "sprint_not_done",
            "sprint_id": current_id,
            "state": current_state,
        }
        print(json.dumps(result, ensure_ascii=False, indent=2))
        sys.exit(1)

    if is_local(state):
        problem = None
        if current_branch() != state.get("branch"):
            problem = {"reason": "wrong_branch", "expected": state.get("branch")}
        elif tracked_changes():
            problem = {"reason": "dirty_worktree", "changes": tracked_changes()}
        if problem:
            print(json.dumps({"dispatch": False, **problem}, ensure_ascii=False, indent=2))
            sys.exit(1)

    if state.get("stop_requested"):
        result = {"dispatch": False, "reason": "stop_requested"}
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    if int(state.get("position", 0)) >= int(state.get("total", 0)):
        state["status"] = "completed"
        state["stop_reason"] = "max_sprints_per_chain_reached"
        state["updated_at"] = now_iso()
        save_state(state)
        log_event("handoff_stop", state, reason="max_sprints_per_chain_reached")
        result = {
            "dispatch": False,
            "reason": "max_sprints_per_chain_reached",
            "chain_id": state["chain_id"],
            "position": state["position"],
            "total": state["total"],
        }
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return

    ready = sp.eligible(sprints)
    if not ready:
        state["status"] = "completed"
        state["stop_reason"] = "queue_empty"
        state["updated_at"] = now_iso()
        save_state(state)
        log_event("handoff_stop", state, reason="queue_empty")
        result = {
            "dispatch": False,
            "reason": "queue_empty",
            "chain_id": state["chain_id"],
        }
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return

    chosen = ready[0]
    if is_local(state):
        state.update(local_fields())
    claim_specific(sp, chosen, state.get("branch"))
    summary = chosen.summary()
    position = int(state["position"]) + 1
    base_branch = config.get("base_branch") or summary.get("base_branch", "dev")
    state["sprint_id"] = summary["id"]
    inspection = inspect_sprint(sp, chosen, config, state)
    objective = build_objective(
        summary,
        position,
        int(state["total"]),
        base_branch,
        inspection=inspection,
        state=state,
    )
    result = {
        "dispatch": True,
        "chain_id": state["chain_id"],
        "sprint": summary,
        "position": position,
        "total": state["total"],
        "remaining_after": max(0, int(state["total"]) - position),
        "objective": objective,
    }
    state.update(
        {
            "position": position,
            "sprint_id": summary["id"],
            "status": "dispatching",
            "last_session_id": None,
            "heartbeat_at": None,
            "updated_at": now_iso(),
            "last_handoff": {
                "sprint_id": current_id,
                "at": now_iso(),
                "result": result,
            },
        }
    )
    save_state(state)
    log_event("handoff", state, from_sprint=current_id, to_sprint=summary["id"])
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(result["objective"])


def cmd_session(args) -> None:
    state = load_state()
    if not state:
        result = {"ok": False, "reason": "no_state"}
    else:
        stamp = now_iso()
        state["last_session_id"] = args.session_id
        state["status"] = "active"
        state["heartbeat_at"] = stamp
        state["updated_at"] = stamp
        save_state(state)
        log_event("session", state, session_id=args.session_id)
        result = {"ok": True, "session_id": args.session_id}
    print_or_json(
        result,
        args.json,
        f"Session registered: {args.session_id}" if result.get("ok") else "No active chain.",
    )


def cmd_heartbeat(args) -> None:
    state = load_state()
    if not state:
        result = {"ok": False, "reason": "no_state"}
    else:
        stamp = now_iso()
        state["heartbeat_at"] = stamp
        state["updated_at"] = stamp
        save_state(state)
        result = {"ok": True, "heartbeat_at": stamp, "sprint_id": state.get("sprint_id")}
    print_or_json(
        result,
        args.json,
        f"Heartbeat: {result.get('heartbeat_at')}" if result.get("ok") else "No active chain.",
    )


def cmd_dispatch_failed(args) -> None:
    state = load_state()
    if not state:
        result = {"ok": False, "reason": "no_state"}
    else:
        state["status"] = "dispatch_failed"
        state["stop_reason"] = args.reason
        state["updated_at"] = now_iso()
        save_state(state)
        log_event("dispatch_failed", state, reason=args.reason)
        result = {
            "ok": True,
            "status": "dispatch_failed",
            "reason": args.reason,
            "sprint_id": state.get("sprint_id"),
        }
    print_or_json(result, args.json)


def cmd_status(args) -> None:
    config = load_config()
    sp = load_sprint_module()
    sprints = sp.load_all()
    running = [s.summary() for s in sprints if s.state == "running"]
    ready = [s.summary() for s in sp.eligible(sprints)[:3]]
    state = load_state()
    result = {
        "config": config,
        "state": state,
        "running": running,
        "next_eligible": ready,
        "last_events": read_history(5),
    }
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    if state:
        print(
            f"Chain {state.get('chain_id')}: sprint {state.get('position')}/{state.get('total')} "
            f"({state.get('sprint_id')}) — status {state.get('status')}"
            + (
                f", stop requested: {state.get('stop_reason')}"
                if state.get("stop_requested")
                else ""
            )
        )
        if is_local(state):
            print(f"Local chain on {state.get('branch')}: no push, pull request or merge")
        if state.get("last_session_id"):
            print(f"Last session: {state.get('last_session_id')}")
        if state.get("heartbeat_at"):
            print(f"Last heartbeat: {state.get('heartbeat_at')}")
    else:
        print("No active chain.")
    if running:
        for item in running:
            print(f"Running: {item['id']} — {item['title']}")
    else:
        print("Running: none")
    if ready:
        print("Next eligible:")
        for item in ready:
            print(f"  [{item['priority']}] {item['id']} — {item['title']}")
    else:
        print("Next eligible: none")


def cmd_history(args) -> None:
    events = read_history(args.limit)
    if args.json:
        print(json.dumps(events, ensure_ascii=False, indent=2))
        return
    if not events:
        print("No events.")
        return
    for event in events:
        extras = {
            k: v
            for k, v in event.items()
            if k not in ("ts", "event", "chain_id", "position", "total", "sprint_id")
        }
        suffix = f" {json.dumps(extras, ensure_ascii=False)}" if extras else ""
        print(
            f"{event.get('ts')} {event.get('event')} "
            f"{event.get('sprint_id') or ''} ({event.get('position')}/{event.get('total')}){suffix}"
        )


def cmd_stop(args) -> None:
    state = load_state()
    if not state:
        result = {"ok": False, "reason": "no_state"}
    else:
        state["stop_requested"] = True
        state["status"] = "stopped"
        state["stop_reason"] = "requested by the user"
        state["updated_at"] = now_iso()
        save_state(state)
        log_event("stop", state, reason=state["stop_reason"])
        result = {
            "ok": True,
            "chain_id": state["chain_id"],
            "sprint_id": state.get("sprint_id"),
            "message": "No other sprint will be chained. If a goal is active, pause it with /goal pause.",
        }
    print_or_json(result, args.json, result.get("message") or "No active chain.")


def cmd_close(args) -> None:
    state = load_state()
    if not state:
        result = {"ok": False, "reason": "no_state"}
    else:
        state["status"] = "closed"
        state["stop_requested"] = True
        state["stop_reason"] = args.reason
        state["updated_at"] = now_iso()
        save_state(state)
        log_event("close", state, reason=args.reason)
        result = {
            "ok": True,
            "chain_id": state["chain_id"],
            "stop_reason": args.reason,
        }
    print_or_json(
        result,
        args.json,
        f"Chain closed: {args.reason}" if result.get("ok") else "No active chain.",
    )


def cmd_watchdog(args) -> None:
    config = load_config()
    watchdog = config.get("watchdog", {})
    if not watchdog.get("enabled", True):
        result = {"action": "none", "reason": "watchdog_disabled"}
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    sp = load_sprint_module()
    sprints = sp.load_all()
    running = [s for s in sprints if s.state == "running"]
    if not running:
        result = {"action": "none", "reason": "no_running_sprint"}
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    target = running[0]
    state = load_state()
    if state and (
        state.get("stop_requested") or state.get("status") in ("stopped", "closed")
    ):
        result = {
            "action": "none",
            "reason": "stop_requested",
            "sprint_id": target.id,
        }
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    if state and state.get("status") == "dispatch_failed":
        result = {
            "action": "none",
            "reason": "dispatch_failed",
            "sprint_id": target.id,
        }
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    if not watchdog.get("resume_paused_goal", True):
        result = {
            "action": "none",
            "reason": "resume_disabled",
            "sprint_id": target.id,
        }
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return

    interval = int(watchdog.get("interval_minutes", 15))
    stale_after = int(watchdog.get("stale_after_minutes") or max(interval * 2, 1))
    if state and state.get("sprint_id") == target.id:
        status = state.get("status")
        last_activity = state.get("heartbeat_at") or state.get("updated_at")
        age = minutes_since(last_activity)
        if status == "dispatching" and (age is None or age < stale_after):
            result = {
                "action": "none",
                "reason": "dispatching",
                "sprint_id": target.id,
                "age_minutes": round(age, 1) if age is not None else None,
            }
            print(json.dumps(result, ensure_ascii=False, indent=2))
            return
        last_session_id = state.get("last_session_id")
        if last_session_id and (age is None or age < stale_after):
            result = {
                "action": "none",
                "reason": "session_recently_active",
                "sprint_id": target.id,
                "last_session_id": last_session_id,
                "age_minutes": round(age, 1) if age is not None else None,
                "stale_after_minutes": stale_after,
            }
            print(json.dumps(result, ensure_ascii=False, indent=2))
            return

    if state and state.get("sprint_id") == target.id:
        position = int(state.get("position", 1))
        total = int(state.get("total", config.get("max_sprints_per_chain", 3)))
        last_session_id = state.get("last_session_id")
        last_activity = state.get("heartbeat_at") or state.get("updated_at")
    else:
        position = 1
        total = int(config.get("max_sprints_per_chain", 3))
        last_session_id = None
        last_activity = None
    age = minutes_since(last_activity)
    base_branch = config.get("base_branch") or target.summary().get("base_branch", "dev")
    inspection = inspect_sprint(sp, target, config, state)
    objective = build_objective(
        target.summary(),
        position,
        total,
        base_branch,
        resume=True,
        inspection=inspection,
        state=state,
    )
    result = {
        "action": "resume_candidate",
        "sprint": target.summary(),
        "position": position,
        "total": total,
        "last_session_id": last_session_id,
        "last_activity": last_activity,
        "age_minutes": round(age, 1) if age is not None else None,
        "stale_after_minutes": stale_after,
        "objective": objective,
        "instructions": (
            "Check that no goal session is working on this sprint "
            "(openchamber session.status / session.list withStatus of last_session_id). "
            "Only if there is no active session, dispatch the objective in a new session with goal=true "
            "and register its id with `sprint_goals.py session <id>`."
        ),
    }
    if not args.dry_run:
        log_event(
            "watchdog_resume_candidate",
            state if state and state.get("sprint_id") == target.id else None,
            sprint_id=target.id,
            last_session_id=last_session_id,
            age_minutes=round(age, 1) if age is not None else None,
        )
    print(json.dumps(result, ensure_ascii=False, indent=2))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    config = sub.add_parser("config")
    config.add_argument("--json", action="store_true")

    preflight = sub.add_parser("preflight")
    preflight.add_argument("--local", action="store_true")
    preflight.add_argument("--json", action="store_true")

    inspect = sub.add_parser("inspect")
    inspect.add_argument("id", nargs="?")
    inspect.add_argument("--json", action="store_true")

    start = sub.add_parser("start")
    start.add_argument("--local", action="store_true")
    start.add_argument("id", nargs="?")
    start.add_argument("--dry-run", action="store_true")
    start.add_argument("--max-chain", type=int, default=None)
    start.add_argument("--skip-preflight", action="store_true")
    start.add_argument("--json", action="store_true")

    resume = sub.add_parser("resume")
    resume.add_argument("--local", action="store_true")
    resume.add_argument("id", nargs="?")
    resume.add_argument("--max-chain", type=int, default=None)
    resume.add_argument("--skip-preflight", action="store_true")
    resume.add_argument("--json", action="store_true")

    handoff = sub.add_parser("handoff")
    handoff.add_argument("--json", action="store_true")

    session = sub.add_parser("session")
    session.add_argument("session_id")
    session.add_argument("--json", action="store_true")

    heartbeat = sub.add_parser("heartbeat")
    heartbeat.add_argument("--json", action="store_true")

    failed = sub.add_parser("dispatch-failed")
    failed.add_argument("--reason", required=True)
    failed.add_argument("--json", action="store_true")

    status = sub.add_parser("status")
    status.add_argument("--json", action="store_true")

    history = sub.add_parser("history")
    history.add_argument("--limit", type=int, default=20)
    history.add_argument("--json", action="store_true")

    stop = sub.add_parser("stop")
    stop.add_argument("--json", action="store_true")

    close = sub.add_parser("close")
    close.add_argument("--reason", required=True)
    close.add_argument("--json", action="store_true")

    watchdog = sub.add_parser("watchdog")
    watchdog.add_argument("--dry-run", action="store_true")
    watchdog.add_argument("--json", action="store_true")

    args = parser.parse_args()
    handlers = {
        "config": cmd_config,
        "preflight": cmd_preflight,
        "inspect": cmd_inspect,
        "start": cmd_start,
        "resume": cmd_resume,
        "handoff": cmd_handoff,
        "session": cmd_session,
        "heartbeat": cmd_heartbeat,
        "dispatch-failed": cmd_dispatch_failed,
        "status": cmd_status,
        "history": cmd_history,
        "stop": cmd_stop,
        "close": cmd_close,
        "watchdog": cmd_watchdog,
    }
    handlers[args.command](args)


if __name__ == "__main__":
    main()
