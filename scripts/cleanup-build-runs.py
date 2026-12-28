#!/usr/bin/env python3
"""Prune old Actions builds only; no Releases/tags or unrelated workflows."""

import argparse
from datetime import datetime
import json
import os
import re
import sys
from urllib.error import HTTPError
from urllib.parse import quote, urlsplit
from urllib.request import Request, urlopen

WORKFLOWS = ("build-kernel.yml", "build-debian13.yml", "build-lk1st.yml")
KEEP = 3
API = "https://api.github.com"


def run_key(run):
    return (datetime.fromisoformat(run["created_at"].replace("Z", "+00:00")), run["id"])


def retention_plan(runs):
    """Keep three successful runs by creation time per workflow, plus newer diagnostics."""
    ordered = sorted(runs, key=run_key, reverse=True)
    successes = [
        run for run in ordered
        if run["status"] == "completed" and run["conclusion"] == "success"
    ]
    protected = successes[:KEEP]
    if len(protected) < KEEP:
        return protected, []
    cutoff = run_key(protected[-1])
    candidates = [
        run for run in ordered
        if run["status"] == "completed" and run_key(run) < cutoff
    ]
    return protected, candidates


class Api:
    def __init__(self, repo, token):
        if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repo):
            raise ValueError("Repository must have the form OWNER/REPO")
        self.repo_path = "/repos/" + repo
        self.headers = {
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "jz03-build-retention",
        }
        if token:
            self.headers["Authorization"] = "Bearer " + token

    def request(self, path, method="GET"):
        url = API + path if path.startswith("/") else path
        parsed = urlsplit(url)
        if (parsed.scheme, parsed.netloc) != ("https", "api.github.com"):
            raise ValueError("Refusing non-GitHub pagination URL")
        req = Request(url, headers=self.headers, method=method)
        with urlopen(req, timeout=60) as response:
            if method == "DELETE":
                if response.status != 204:
                    raise RuntimeError("Unexpected DELETE response")
                return None, None
            data = json.load(response)
            link = response.headers.get("Link", "")
            match = re.search(r'<([^>]+)>;\s*rel="next"', link)
            return data, match.group(1) if match else None

    def workflow_runs(self, workflow):
        if workflow not in WORKFLOWS:
            raise ValueError("Workflow is not a build workflow")
        workflow_path = self.repo_path + "/actions/workflows/" + quote(workflow)
        info, _ = self.request(workflow_path)
        if info["path"] != ".github/workflows/" + workflow:
            raise RuntimeError("Workflow path mismatch")
        workflow_id = info["id"]
        path = self.repo_path + f"/actions/workflows/{workflow_id}/runs?per_page=100"
        rows, ids, pages = [], set(), set()
        expected = None
        while path:
            if path in pages:
                raise RuntimeError("Pagination cycle")
            pages.add(path)
            data, path = self.request(path)
            count = data["total_count"]
            if expected is None:
                expected = count
            if count != expected:
                raise RuntimeError("Workflow run listing changed; rerun cleanup")
            for run in data["workflow_runs"]:
                if run["workflow_id"] != workflow_id or run["id"] in ids:
                    raise RuntimeError("Unexpected or duplicate run in pagination")
                ids.add(run["id"])
                rows.append(run)
        if len(rows) != expected:
            raise RuntimeError("Incomplete run listing; refusing deletion")
        return workflow_id, rows

    def get_run(self, run_id):
        row, _ = self.request(self.repo_path + f"/actions/runs/{run_id}")
        return row

    def delete_run(self, run_id):
        self.request(self.repo_path + f"/actions/runs/{run_id}", "DELETE")


def describe(run):
    return (
        f"#{run['id']}  {run['created_at']}  "
        f"{run['status']}/{run['conclusion']}"
    )


def cleanup(api, apply=False):
    # Finish ALL pagination and planning before making the first destructive request.
    plans = []
    for workflow in WORKFLOWS:
        workflow_id, runs = api.workflow_runs(workflow)
        protected, candidates = retention_plan(runs)
        plans.append((workflow, workflow_id, protected, candidates))

    report = [
        f"### Build retention ({'delete' if apply else 'dry-run'})",
        "",
        "Keeping 3 successful runs per build workflow and newer diagnostics.",
        "Active runs and all unrelated workflows, releases and tags are untouched.",
    ]

    def log(message):
        print(message)
        report.append(message)

    try:
        for workflow, workflow_id, protected, candidates in plans:
            log(f"\n#### {workflow}")
            for run in protected:
                log(f"- KEEP {describe(run)}")
            if len(protected) < KEEP:
                log("- Fewer than 3 successes: nothing will be removed.")
            for run in candidates:
                if not apply:
                    log(f"- WOULD DELETE {describe(run)}")
                    continue
                # A completed run can be re-run. Recheck protected successes and
                # candidate identity/status before every DELETE.
                for kept in protected:
                    check = api.get_run(kept["id"])
                    if (check["workflow_id"] != workflow_id
                            or check["status"] != "completed"
                            or check["conclusion"] != "success"):
                        raise RuntimeError("Protected runs changed; rerun cleanup")
                current = api.get_run(run["id"])
                if (current["workflow_id"] != workflow_id
                        or current["status"] != "completed"
                        or current.get("run_attempt") != run.get("run_attempt")
                        or run_key(current) != run_key(run)
                        or current["conclusion"] != run["conclusion"]):
                    log(f"- SKIP changed run #{run['id']}")
                    continue
                api.delete_run(run["id"])
                log(f"- DELETED {describe(run)} (run and its artifacts/logs)")
    finally:
        summary = os.environ.get("GITHUB_STEP_SUMMARY")
        if summary:
            with open(summary, "a", encoding="utf-8") as file:
                file.write("\n".join(report) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY"),
                        help="OWNER/REPO (or GITHUB_REPOSITORY)")
    parser.add_argument("--apply", action="store_true",
                        help="Actually delete; default is read-only dry-run")
    args = parser.parse_args()
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if not args.repo:
        parser.error("--repo or GITHUB_REPOSITORY is required")
    if args.apply and not token:
        parser.error("Deletion requires GH_TOKEN or GITHUB_TOKEN with Actions: write")
    try:
        cleanup(Api(args.repo, token), args.apply)
    except (HTTPError, OSError, RuntimeError, ValueError, KeyError) as exc:
        print(f"Cleanup stopped: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
