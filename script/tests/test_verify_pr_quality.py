import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "verify_pr_quality", Path(__file__).resolve().parents[1] / "verify_pr_quality.py")
quality = importlib.util.module_from_spec(spec)
spec.loader.exec_module(quality)


class VerifyPRQualityTests(unittest.TestCase):
    def setUp(self):
        self.pr = {"merged_at": "today", "merge_commit_sha": "squash",
                   "base": {"ref": "main", "repo": {"full_name": "owner/repo"}},
                   "head": {"sha": "head"}}
        self.run_info = {"event": "pull_request", "head_sha": "head", "conclusion": "success",
                         "id": 123, "html_url": "https://github.com/owner/repo/actions/runs/123"}
        self.job = {"head_sha": "head", "name": "quality", "conclusion": "success"}
        self.responses = {
            "repos/owner/repo/commits/squash/pulls": [self.pr],
            "repos/owner/repo/git/commits/squash": {"tree": {"sha": "same"}},
            "repos/owner/repo/git/commits/head": {"tree": {"sha": "same"}},
            "repos/owner/repo/actions/workflows/quality.yml/runs?event=pull_request&head_sha=head":
                {"workflow_runs": [self.run_info]},
            "repos/owner/repo/actions/runs/123/jobs": {"jobs": [self.job]},
        }

    def verify(self):
        with patch.object(quality, "api", side_effect=self.responses.__getitem__):
            return quality.verified_run("owner/repo", "squash")

    def test_matching_squash_reuses_successful_build(self):
        self.assertEqual(self.verify(), self.run_info["html_url"])

    def test_merge_must_match_the_push_and_target_main(self):
        for key, value in [("merged_at", None), ("merge_commit_sha", "other"),
                           ("base", {"ref": "other"})]:
            with self.subTest(key=key), patch.dict(self.pr, {key: value}):
                self.assertIsNone(self.verify())

    def test_tree_drift_requires_full_build(self):
        self.responses["repos/owner/repo/git/commits/head"]["tree"]["sha"] = "different"
        self.assertIsNone(self.verify())

    def test_unverified_runs_cannot_be_reused(self):
        for key, value in [("event", "push"), ("head_sha", "older"), ("conclusion", "failure")]:
            with self.subTest(key=key), patch.dict(self.run_info, {key: value}):
                self.assertIsNone(self.verify())

    def test_missing_or_skipped_quality_job_requires_full_build(self):
        for key, value in [("name", "verify-source"), ("head_sha", "older"),
                           ("conclusion", "skipped"), ("conclusion", "cancelled")]:
            with self.subTest(key=key), patch.dict(self.job, {key: value}):
                self.assertIsNone(self.verify())
