#!/usr/bin/env python3
"""Deterministic management of the sprints stored in the repo.

Sprints are Markdown files with simple YAML frontmatter in
docs/sprints/{queue,running,blocked,done,cancelled}/. This script lists, validates,
chooses and moves sprints without the model having to interpret free text.

Usage:
    sprint.py init
    sprint.py status [--json]
    sprint.py new-id
    sprint.py validate [SPRINT-ID]
    sprint.py next [--json]
    sprint.py claim-next [--json]
    sprint.py claim SPRINT-ID [--json]
    sprint.py block SPRINT-ID --reason "..."
    sprint.py unblock SPRINT-ID --decision "..."
    sprint.py retry SPRINT-ID --reason "..."
    sprint.py cancel SPRINT-ID --reason "..."
    sprint.py finish SPRINT-ID [--pr URL] [--merge-commit SHA]
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

STATES = ["queue", "running", "blocked", "done", "cancelled"]
REQUIRED_FIELDS = [
    "id",
    "title",
    "slug",
    "status",
    "priority",
    "created_at",
    "depends_on",
    "base_branch",
    "target_branch",
    "executor_model",
    "auto_merge",
    "max_fix_rounds",
]


def repo_root() -> Path:
    """Repo root: walk up from the cwd looking for .git or docs/sprints/."""
    here = Path.cwd().resolve()
    for candidate in [here, *here.parents]:
        if (candidate / ".git").exists() or (candidate / "docs" / "sprints").is_dir():
            return candidate
    return here


ROOT = repo_root()
SPRINTS = ROOT / "docs" / "sprints"


def now_iso() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")


def parse_frontmatter(text: str) -> tuple[dict, str]:
    """Parses the YAML subset used by the template. No dependencies."""
    if not text.startswith("---\n"):
        return {}, text
    end = text.find("\n---", 4)
    if end == -1:
        return {}, text
    raw = text[4:end]
    body = text[end + 4 :].lstrip("\n")
    data: dict = {}
    for line in raw.splitlines():
        line = line.split(" #", 1)[0].rstrip()
        if not line.strip() or ":" not in line:
            continue
        key, _, value = line.partition(":")
        key, value = key.strip(), value.strip()
        if value.startswith("[") and value.endswith("]"):
            inner = value[1:-1].strip()
            data[key] = [v.strip().strip("\"'") for v in inner.split(",") if v.strip()]
        elif value.lower() in ("true", "false"):
            data[key] = value.lower() == "true"
        elif re.fullmatch(r"-?\d+", value):
            data[key] = int(value)
        else:
            data[key] = value.strip("\"'")
    return data, body


def render_frontmatter(data: dict) -> str:
    lines = ["---"]
    for key, value in data.items():
        if isinstance(value, list):
            rendered = "[" + ", ".join(str(v) for v in value) + "]"
        elif isinstance(value, bool):
            rendered = "true" if value else "false"
        elif isinstance(value, str) and (":" in value or value.startswith("#")):
            rendered = json.dumps(value, ensure_ascii=False)
        else:
            rendered = str(value)
        lines.append(f"{key}: {rendered}")
    lines.append("---")
    return "\n".join(lines) + "\n\n"


class Sprint:
    def __init__(self, path: Path, state: str):
        self.path = path
        self.state = state
        text = path.read_text(encoding="utf-8")
        self.data, self.body = parse_frontmatter(text)

    @property
    def id(self) -> str:
        return str(self.data.get("id", self.path.stem))

    @property
    def priority(self) -> int:
        value = self.data.get("priority", 0)
        return value if isinstance(value, int) else 0

    def save(self) -> None:
        self.path.write_text(
            render_frontmatter(self.data) + self.body, encoding="utf-8"
        )

    def summary(self) -> dict:
        return {
            "id": self.id,
            "title": self.data.get("title", ""),
            "state": self.state,
            "priority": self.priority,
            "path": str(self.path.relative_to(ROOT)),
            "depends_on": self.data.get("depends_on", []),
            "auto_merge": self.data.get("auto_merge", True),
            "base_branch": self.data.get("base_branch", "dev"),
            "target_branch": self.data.get("target_branch", "dev"),
            "executor_model": self.data.get("executor_model", "sonnet"),
            "max_fix_rounds": self.data.get("max_fix_rounds", 2),
            "branch": f"sprint/{self.id.lower()}-{self.data.get('slug', '')}",
        }


def load_all() -> list[Sprint]:
    sprints = []
    for state in STATES:
        folder = SPRINTS / state
        if not folder.is_dir():
            continue
        for path in sorted(folder.glob("*.md")):
            sprints.append(Sprint(path, state))
    return sprints


def find(sprint_id: str) -> Sprint:
    matches = [s for s in load_all() if s.id == sprint_id]
    if not matches:
        sys.exit(f"No sprint exists with id {sprint_id}")
    if len(matches) > 1:
        paths = ", ".join(str(m.path.relative_to(ROOT)) for m in matches)
        sys.exit(f"Duplicate id {sprint_id}: {paths}")
    return matches[0]


def section(body: str, heading: str) -> str:
    match = re.search(
        rf"^## {re.escape(heading)}\s*$\n(.*?)(?=^## |\Z)",
        body,
        flags=re.MULTILINE | re.DOTALL,
    )
    return match.group(1).strip() if match else ""


def validate(sprint: Sprint) -> list[str]:
    errors = []
    for field in REQUIRED_FIELDS:
        if field not in sprint.data:
            errors.append(f"missing field {field} in frontmatter")
    if sprint.data.get("status") != sprint.state:
        errors.append(
            f"status={sprint.data.get('status')} does not match folder {sprint.state}/"
        )
    questions = section(sprint.body, "Preguntas abiertas")
    if questions and "(ninguna)" not in questions:
        errors.append("open questions are still unresolved")
    criteria = section(sprint.body, "Criterios de aceptación")
    if "- [ ]" not in criteria and "- [x]" not in criteria:
        errors.append("there are no checkable acceptance criteria")
    verification = section(sprint.body, "Verificación")
    if not verification:
        errors.append("the verification section is missing")
    known = {s.id for s in load_all()}
    for dep in sprint.data.get("depends_on", []) or []:
        if dep not in known:
            errors.append(f"depends on {dep}, which does not exist")
    return errors


def eligible(sprints: list[Sprint]) -> list[Sprint]:
    done_ids = {s.id for s in sprints if s.state == "done"}
    ready = [
        s
        for s in sprints
        if s.state == "queue"
        and all(dep in done_ids for dep in (s.data.get("depends_on") or []))
        and not validate(s)
    ]
    ready.sort(
        key=lambda s: (-s.priority, str(s.data.get("created_at", "")), s.id)
    )
    return ready


def move(sprint: Sprint, new_state: str) -> Sprint:
    dest_dir = SPRINTS / new_state
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest = dest_dir / sprint.path.name
    if dest.exists():
        sys.exit(f"{dest.relative_to(ROOT)} already exists; refusing to overwrite")
    sprint.data["status"] = new_state
    sprint.path.rename(dest)
    sprint.path = dest
    sprint.state = new_state
    sprint.save()
    return sprint


def append_log(sprint: Sprint, line: str) -> None:
    marker = "## Registro de ejecución"
    if marker in sprint.body:
        sprint.body = sprint.body.rstrip() + f"\n- {line}\n"
    else:
        sprint.body = sprint.body.rstrip() + f"\n\n{marker}\n\n- {line}\n"


def cmd_init(_args) -> None:
    for state in STATES:
        folder = SPRINTS / state
        folder.mkdir(parents=True, exist_ok=True)
        keep = folder / ".gitkeep"
        if not keep.exists() and not any(folder.glob("*.md")):
            keep.touch()
    print(f"Structure created in {SPRINTS.relative_to(ROOT)}/: {', '.join(STATES)}")


def cmd_status(args) -> None:
    sprints = load_all()
    if args.json:
        print(json.dumps([s.summary() for s in sprints], ensure_ascii=False, indent=2))
        return
    if not sprints:
        print("No sprints yet. Create the first one with /sprint new <idea>.")
        return
    for state in STATES:
        group = [s for s in sprints if s.state == state]
        if not group:
            continue
        group.sort(key=lambda s: (-s.priority, s.id))
        print(f"\n{state}/ ({len(group)})")
        for sprint in group:
            print(
                f"  [{sprint.priority:>3}] {sprint.id} — {sprint.data.get('title', '')}"
            )


def cmd_new_id(_args) -> None:
    numbers = []
    for sprint in load_all():
        match = re.search(r"(\d+)$", sprint.id)
        if match:
            numbers.append(int(match.group(1)))
    print(f"SPRINT-{(max(numbers) + 1) if numbers else 1:03d}")


def cmd_validate(args) -> None:
    targets = [find(args.id)] if args.id else load_all()
    failed = False
    for sprint in targets:
        errors = validate(sprint)
        if errors:
            failed = True
            print(f"{sprint.id} ({sprint.state}/):")
            for error in errors:
                print(f"  - {error}")
        else:
            print(f"{sprint.id} ({sprint.state}/): ok")
    if failed:
        sys.exit(1)


def cmd_next(args) -> None:
    ready = eligible(load_all())
    if not ready:
        print("null" if args.json else "No eligible sprints in queue/.")
        return
    chosen = ready[0]
    if args.json:
        print(json.dumps(chosen.summary(), ensure_ascii=False, indent=2))
    else:
        print(f"{chosen.id} — {chosen.data.get('title', '')} (priority {chosen.priority})")


def cmd_claim_next(args) -> None:
    sprints = load_all()
    running = [s for s in sprints if s.state == "running"]
    if running:
        current = running[0]
        print(
            json.dumps(
                {"claimed": None, "running": current.summary()},
                ensure_ascii=False,
                indent=2,
            )
        )
        return
    ready = eligible(sprints)
    if not ready:
        print(json.dumps({"claimed": None, "running": None}, ensure_ascii=False))
        return
    chosen = move(ready[0], "running")
    append_log(chosen, f"Start: {now_iso()}")
    append_log(chosen, f"Branch: {chosen.summary()['branch']}")
    chosen.save()
    print(
        json.dumps(
            {"claimed": chosen.summary(), "running": None},
            ensure_ascii=False,
            indent=2,
        )
    )


def cmd_claim(args) -> None:
    sprints = load_all()
    target = find(args.id)
    if target.state == "running":
        if args.json:
            print(
                json.dumps(
                    {"claimed": None, "running": target.summary()},
                    ensure_ascii=False,
                    indent=2,
                )
            )
        else:
            print(f"{target.id} is already in running/")
        return
    if target.state != "queue":
        sys.exit(
            f"{args.id} is in {target.state}/; sprints can only be claimed from queue/"
        )
    running = [s for s in sprints if s.state == "running"]
    if running:
        sys.exit(f"There is already a sprint in running/: {running[0].id}")
    errors = validate(target)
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
            f"{args.id} depends on {', '.join(missing)}, which are not in done/"
        )
    chosen = move(target, "running")
    append_log(chosen, f"Start: {now_iso()}")
    append_log(chosen, f"Branch: {chosen.summary()['branch']}")
    chosen.save()
    if args.json:
        print(
            json.dumps(
                {"claimed": chosen.summary(), "running": None},
                ensure_ascii=False,
                indent=2,
            )
        )
    else:
        print(
            f"{chosen.id} -> running/ (branch {chosen.summary()['branch']})"
        )


def cmd_block(args) -> None:
    sprint = find(args.id)
    if sprint.state not in ("queue", "running"):
        sys.exit(f"{args.id} is in {sprint.state}/; only queue/ or running/ sprints can be blocked")
    append_log(sprint, f"Blocked {now_iso()}: {args.reason}")
    sprint = move(sprint, "blocked")
    print(f"{sprint.id} -> blocked/: {args.reason}")


def cmd_unblock(args) -> None:
    sprint = find(args.id)
    if sprint.state != "blocked":
        sys.exit(f"{args.id} is in {sprint.state}/, not in blocked/")
    if args.decision:
        heading = "## Decisiones ya tomadas"
        if heading in sprint.body:
            sprint.body = sprint.body.replace(
                heading, f"{heading}\n\n- {args.decision}", 1
            )
        sprint.body = re.sub(
            r"(## Preguntas abiertas\s*\n).*?(?=\n## |\Z)",
            r"\1\n- (ninguna)\n",
            sprint.body,
            flags=re.DOTALL,
        )
        append_log(sprint, f"Unblocked {now_iso()}: {args.decision}")
    errors = validate(sprint)
    # The status still says blocked; it is fixed when moving. Ignore that error here.
    errors = [e for e in errors if not e.startswith("status=")]
    if errors:
        sprint.save()
        sys.exit("Still not valid:\n  - " + "\n  - ".join(errors))
    sprint = move(sprint, "queue")
    print(f"{sprint.id} -> queue/")


def cmd_retry(args) -> None:
    sprint = find(args.id)
    if sprint.state != "blocked":
        sys.exit(f"{args.id} is in {sprint.state}/, not in blocked/")
    append_log(sprint, f"Retry {now_iso()}: {args.reason}")
    sprint = move(sprint, "queue")
    print(f"{sprint.id} -> queue/ (keeps branch and PR if they existed)")


def cmd_cancel(args) -> None:
    sprint = find(args.id)
    if sprint.state in ("done", "cancelled"):
        sys.exit(f"{args.id} is already in {sprint.state}/")
    append_log(sprint, f"Cancelled {now_iso()}: {args.reason}")
    sprint = move(sprint, "cancelled")
    print(f"{sprint.id} -> cancelled/: {args.reason}")


def cmd_finish(args) -> None:
    sprint = find(args.id)
    if sprint.state != "running":
        sys.exit(f"{args.id} is in {sprint.state}/, not in running/")
    if args.pr:
        append_log(sprint, f"PR: {args.pr}")
    if args.merge_commit:
        append_log(sprint, f"Merge (commit): {args.merge_commit}")
    append_log(sprint, f"End: {now_iso()}")
    sprint = move(sprint, "done")
    print(f"{sprint.id} -> done/")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("init")
    status = sub.add_parser("status")
    status.add_argument("--json", action="store_true")
    sub.add_parser("new-id")
    validate_parser = sub.add_parser("validate")
    validate_parser.add_argument("id", nargs="?")
    next_parser = sub.add_parser("next")
    next_parser.add_argument("--json", action="store_true")
    claim = sub.add_parser("claim-next")
    claim.add_argument("--json", action="store_true")
    claim_one = sub.add_parser("claim")
    claim_one.add_argument("id")
    claim_one.add_argument("--json", action="store_true")

    for name in ("block", "retry", "cancel"):
        item = sub.add_parser(name)
        item.add_argument("id")
        item.add_argument("--reason", required=True)

    unblock = sub.add_parser("unblock")
    unblock.add_argument("id")
    unblock.add_argument("--decision", default="")

    finish = sub.add_parser("finish")
    finish.add_argument("id")
    finish.add_argument("--pr", default="")
    finish.add_argument("--merge-commit", default="")

    args = parser.parse_args()
    handlers = {
        "init": cmd_init,
        "status": cmd_status,
        "new-id": cmd_new_id,
        "validate": cmd_validate,
        "next": cmd_next,
        "claim-next": cmd_claim_next,
        "claim": cmd_claim,
        "block": cmd_block,
        "unblock": cmd_unblock,
        "retry": cmd_retry,
        "cancel": cmd_cancel,
        "finish": cmd_finish,
    }
    handlers[args.command](args)


if __name__ == "__main__":
    main()
