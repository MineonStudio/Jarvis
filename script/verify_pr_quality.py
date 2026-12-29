"""Confirm a push contains exactly the source tested by a merged PR."""

import json
import subprocess
import sys


def api(path):
    return json.loads(subprocess.check_output(
        ["gh", "api", path], text=True, timeout=30))


def verified_run(repo, sha):
    root = f"repos/{repo}"
    pulls = api(f"{root}/commits/{sha}/pulls")
    matches = [pr for pr in pulls if pr["merged_at"] and pr["merge_commit_sha"] == sha
               and pr["base"]["ref"] == "main" and pr["base"]["repo"]["full_name"] == repo]
    if len(matches) != 1:
        return None

    # A squash rewrites the commit ID. Compare the actual repository trees.
    head = matches[0]["head"]["sha"]
    tree = api(f"{root}/git/commits/{sha}")["tree"]["sha"]
    if not tree or tree != api(f"{root}/git/commits/{head}")["tree"]["sha"]:
        return None

    runs = api(f"{root}/actions/workflows/quality.yml/runs?event=pull_request&head_sha={head}")
    if not runs["workflow_runs"]:
        return None
    run = runs["workflow_runs"][0]
    if (run["event"] != "pull_request" or run["head_sha"] != head
            or run["conclusion"] != "success"):
        return None
    # A successful workflow can contain skipped jobs. Require the actual build.
    jobs = api(f"{root}/actions/runs/{run['id']}/jobs")["jobs"]
    if any(job["name"] == "quality" and job["head_sha"] == head
           and job["conclusion"] == "success" for job in jobs):
        return run["html_url"]
    return None


if __name__ == "__main__":
    try:
        url = verified_run(sys.argv[1], sys.argv[2])
    except (subprocess.SubprocessError, KeyError, TypeError, ValueError, OSError) as error:
        sys.exit(f"Cannot confirm PR checks: {error}")
    if not url:
        sys.exit("No matching PR with a successful quality job.")
    print(f"Identical source verified by {url}")
