#!/usr/bin/env python3
"""Offline retention and pagination regression tests."""

import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "cleanup_build_runs", Path(__file__).with_name("cleanup-build-runs.py")
)
cleanup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cleanup)


def run(i, workflow_id=1, status="completed", conclusion="success"):
    return {
        "id": workflow_id * 100 + i,
        "workflow_id": workflow_id,
        "created_at": f"2026-01-{i:02}T00:00:00Z",
        "status": status,
        "conclusion": conclusion,
        "run_attempt": 1,
    }


class MockApi:
    def __init__(self):
        self.rows = {}
        self.listed = []
        self.deleted = []
        for workflow_id, name in enumerate(cleanup.WORKFLOWS, 1):
            rows = [run(i, workflow_id) for i in (1, 3, 4, 5, 7)]
            rows += [run(2, workflow_id, "completed", "failure"),
                     run(6, workflow_id, "completed", "failure")]
            rows += [run(8, workflow_id, "queued", None),
                     run(9, workflow_id, "in_progress", None)]
            self.rows[name] = rows

    def workflow_runs(self, workflow):
        self.listed.append(workflow)
        return self.rows[workflow][0]["workflow_id"], self.rows[workflow]

    def get_run(self, run_id):
        return next(dict(r) for rows in self.rows.values() for r in rows if r["id"] == run_id)

    def delete_run(self, run_id):
        assert self.listed == list(cleanup.WORKFLOWS)
        self.deleted.append(run_id)


class MockPages(cleanup.Api):
    def __init__(self, bad=False):
        super().__init__("mjl371/msm8916-jz03-kernel", None)
        self.bad = bad
        self.calls = []

    def request(self, path, method="GET"):
        self.calls.append((path, method))
        if path.endswith("/build-kernel.yml"):
            return {"id": 1, "path": ".github/workflows/build-kernel.yml"}, None
        if path.endswith("/runs?per_page=100"):
            return {"total_count": 4, "workflow_runs": [run(1), run(2)]}, "https://api.github.com/next"
        if path == "https://api.github.com/next":
            return {"total_count": 4, "workflow_runs": [run(3), run(2 if self.bad else 4)]}, None
        raise AssertionError(path)


class Tests(unittest.TestCase):
    def test_keep_three_and_recent_failed(self):
        rows = MockApi().rows[cleanup.WORKFLOWS[0]]
        protected, candidates = cleanup.retention_plan(reversed(rows))
        self.assertEqual([r["id"] for r in protected], [107, 105, 104])
        self.assertEqual([r["id"] for r in candidates], [103, 102, 101])

    def test_fewer_successes(self):
        protected, candidates = cleanup.retention_plan([run(1), run(2, conclusion="failure"), run(3)])
        self.assertEqual(len(protected), 2)
        self.assertEqual(candidates, [])

    def test_old_active_untouched(self):
        protected, candidates = cleanup.retention_plan(
            [run(1, status="in_progress", conclusion=None), run(2, status="queued", conclusion=None),
             run(3), run(4), run(5)]
        )
        self.assertEqual(len(protected), 3)
        self.assertEqual(candidates, [])

    def test_dry_apply_per_workflow(self):
        api = MockApi()
        cleanup.cleanup(api)
        self.assertEqual(api.deleted, [])
        api.listed.clear()
        cleanup.cleanup(api, apply=True)
        self.assertEqual(api.deleted, [103, 102, 101, 203, 202, 201, 303, 302, 301])

    def test_requeued_candidate_skipped(self):
        api = MockApi()
        original = api.get_run

        def get_run(run_id):
            candidate = original(run_id)
            if run_id == 102:
                candidate.update(status="queued", conclusion=None)
            if run_id == 101:
                candidate.update(run_attempt=2)
            return candidate

        api.get_run = get_run
        cleanup.cleanup(api, apply=True)
        self.assertNotIn(102, api.deleted)
        self.assertNotIn(101, api.deleted)

    def test_protected_rerun_aborts(self):
        api = MockApi()
        original = api.get_run

        def get_run(run_id):
            candidate = original(run_id)
            if run_id == 107:
                candidate.update(status="in_progress", conclusion=None)
            return candidate

        api.get_run = get_run
        with self.assertRaises(RuntimeError):
            cleanup.cleanup(api, apply=True)
        self.assertEqual(api.deleted, [])

    def test_all_pages(self):
        api = MockPages()
        workflow_id, rows = api.workflow_runs("build-kernel.yml")
        self.assertEqual(workflow_id, 1)
        self.assertEqual(len(rows), 4)
        self.assertEqual(len(api.calls), 3)
        with self.assertRaises(RuntimeError):
            MockPages(bad=True).workflow_runs("build-kernel.yml")
        with self.assertRaises(ValueError):
            api.workflow_runs("other.yml")


if __name__ == "__main__":
    unittest.main()
