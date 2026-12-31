#!/usr/bin/env python3
"""Lint GitHub Actions workflows and composite actions against the house rules.

usage: workflow_lint.py [--root DIR] [--allow-owner OWNER ...] [--max-timeout N]

Checks every .github/workflows/*.yml and every action.yml under
.github/actions/ (and, with --actions-root, action.yml files anywhere):

- every local `./` action exists;
- every `uses:` of another repository is pinned to a full 40-character commit
  SHA (a tag can be moved), from an allow-listed owner; `docker://` images are
  pinned by digest; local `./` actions are fine;
- no GitHub-hosted runners (ubuntu-*, windows-*, macos-*): they are billed,
  and one workflow on them used a whole month's quota in a day;
- jobs on the homelab runners (arc-runner-set*) have a `container:` (the
  runners reject jobs without one) and a `timeout-minutes:` no larger than
  --max-timeout (a hung job holds a runner slot for GitHub's 6 h default);
- jobs that run cargo cap CARGO_BUILD_JOBS and RUST_TEST_THREADS at 1-4
  (uncapped, cargo starts a rustc per core and the shared node OOM-kills jobs);
- nothing runs `docker version`, which fails without a daemon (the remote
  BuildKit setup has none); use `docker --version`;
- no mapping repeats a key: YAML loaders keep the last silently, but GitHub
  rejects the whole file ("workflow file issue") and runs nothing.

Exits 1 and prints one line per problem if any rule is broken.
"""
import argparse
import glob
import os
import re
import sys

import yaml

DEFAULT_OWNERS = ("actions", "jaydh")
HOSTED = re.compile(r"^(ubuntu|windows|macos)-", re.I)
SHA = re.compile(r"^[0-9a-f]{40}$")
CARGO_CAPS = ("CARGO_BUILD_JOBS", "RUST_TEST_THREADS")
MAX_CARGO_PARALLELISM = 4
# A cargo command (not a path such as /usr/local/cargo), or a loop script whose
# model runs cargo.
RUNS_CARGO = re.compile(r"(?<![\w/.-])cargo[ \t]+[+\-a-z]|scripts/(agent|product|ops)\.sh")
DOCKER_VERSION = re.compile(r"^\s*docker version\b", re.M)


class UniqueKeyLoader(yaml.SafeLoader):
    """SafeLoader that raises on a key repeated within one mapping."""


def _construct_mapping(loader, node, deep=False):
    seen = set()
    for key_node, _ in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in seen:
            raise yaml.constructor.ConstructorError(
                None, None, f"duplicate key {key!r} (line {key_node.start_mark.line + 1})", key_node.start_mark)
        seen.add(key)
    return loader.construct_mapping(node, deep)


UniqueKeyLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _construct_mapping)


def load(path, bad):
    with open(path) as f:
        try:
            return yaml.load(f, Loader=UniqueKeyLoader) or {}
        except yaml.YAMLError as e:
            problem = getattr(e, "problem", None) or str(e)
            mark = getattr(e, "problem_mark", None)
            where = f" (line {mark.line + 1})" if mark is not None and "line" not in problem else ""
            bad.append(f"{path}: invalid workflow YAML: {problem}{where}")
            return {}


def check_uses(where, uses, owners, bad):
    uses = str(uses).strip()
    if uses.startswith("./"):
        # Resolved from the repository root; a missing one fails the job at runtime.
        path = uses.split("@", 1)[0].rstrip("/")
        if not any(os.path.isfile(os.path.join(path, f)) for f in ("action.yml", "action.yaml", "Dockerfile")) \
                and not os.path.isfile(path):
            bad.append(f"{where}: {uses}: no action.yml (or reusable workflow) at {path}")
        return
    if uses.startswith("docker://"):
        if "@sha256:" not in uses:
            bad.append(f"{where}: {uses} is not pinned by digest (@sha256:...)")
        return
    if "@" not in uses:
        bad.append(f"{where}: {uses} has no version")
        return
    name, ref = uses.rsplit("@", 1)
    owner = name.split("/", 1)[0]
    if owner not in owners:
        bad.append(f"{where}: {uses}: owner '{owner}' is not allow-listed ({', '.join(owners)})")
    if not SHA.match(ref):
        bad.append(f"{where}: {uses} is not pinned to a full commit SHA")


def runner_labels(runs_on):
    if isinstance(runs_on, dict):
        runs_on = runs_on.get("labels", runs_on.get("group", ""))
    if isinstance(runs_on, str):
        return [runs_on]
    return [str(x) for x in (runs_on or [])]


def capped(value):
    return str(value).isdigit() and 1 <= int(value) <= MAX_CARGO_PARALLELISM


def lint_steps(where, steps, owners, bad):
    for i, step in enumerate(steps or []):
        if not isinstance(step, dict):
            continue
        label = step.get("name") or step.get("uses") or f"step {i + 1}"
        if "uses" in step:
            check_uses(f"{where} '{label}'", step["uses"], owners, bad)
        if DOCKER_VERSION.search(str(step.get("run", ""))):
            bad.append(f"{where} '{label}': runs 'docker version' (fails without a daemon; use 'docker --version')")


def lint_workflow(path, wf, owners, max_timeout, bad):
    for name, job in (wf.get("jobs") or {}).items():
        where = f"{path}: job '{name}'"
        if not isinstance(job, dict):
            continue
        if "uses" in job:  # reusable workflow call: runs-on etc. live in the callee
            check_uses(where, job["uses"], owners, bad)
            continue
        labels = runner_labels(job.get("runs-on"))
        if any(HOSTED.match(l) for l in labels):
            bad.append(f"{where} runs on a GitHub-hosted runner ({', '.join(labels)}); use the homelab runners")
        homelab = any("arc-runner-set" in l for l in labels) or "${{" in " ".join(labels)
        if homelab and not job.get("container"):
            bad.append(f"{where} runs on the homelab runners without a 'container:'")
        if homelab and "timeout-minutes" not in job:
            bad.append(f"{where} has no 'timeout-minutes:'")
        t = job.get("timeout-minutes")
        if homelab and isinstance(t, (int, float)) and t > max_timeout:
            bad.append(f"{where} timeout-minutes {t} exceeds {max_timeout}")
        steps = job.get("steps") or []
        lint_steps(where, steps, owners, bad)
        if any(RUNS_CARGO.search(str(s.get("run", ""))) for s in steps if isinstance(s, dict)):
            env = {**(wf.get("env") or {}), **(job.get("env") or {})}
            for var in CARGO_CAPS:
                # A step's env overrides the job's, so check those too.
                overrides = [s["env"][var] for s in steps if isinstance(s, dict) and var in (s.get("env") or {})]
                if not all(capped(v) for v in [env.get(var), *overrides]):
                    bad.append(f"{where} runs cargo without {var} between 1 and {MAX_CARGO_PARALLELISM}")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", default=".")
    ap.add_argument("--allow-owner", action="append", default=[], help="extra allow-listed action owner")
    ap.add_argument("--max-timeout", type=int, default=120)
    ap.add_argument("--actions-root", action="store_true", help="also lint action.yml files anywhere (for jaydh/ci itself)")
    a = ap.parse_args(argv)
    owners = tuple(DEFAULT_OWNERS) + tuple(a.allow_owner)
    os.chdir(a.root)
    bad = []
    files = sorted(glob.glob(".github/workflows/*.yml") + glob.glob(".github/workflows/*.yaml"))
    for path in files:
        lint_workflow(path, load(path, bad), owners, a.max_timeout, bad)
    actions = glob.glob(".github/actions/*/action.y*ml")
    if a.actions_root:
        actions += [p for p in glob.glob("**/action.y*ml", recursive=True) if not p.startswith(".github/")]
    for path in sorted(set(actions)):
        act = load(path, bad)
        lint_steps(path, (act.get("runs") or {}).get("steps"), owners, bad)
    for line in bad:
        print(line, file=sys.stderr)
    print(f"workflow-lint: {len(files)} workflows, {len(set(actions))} actions, {len(bad)} problems", file=sys.stderr)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
