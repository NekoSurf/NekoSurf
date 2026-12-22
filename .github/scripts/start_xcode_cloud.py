#!/usr/bin/env python3
"""Start Xcode Cloud's build of a release's tag, unless it's built already.

Xcode Cloud used to start when GitHub told it of a new tag, but it missed
that for beta-v0.13.1+346, leaving the release off TestFlight; its workflows
now only start by hand. Prepare Release runs this once the tag is pushed, and
Start Xcode Cloud build for any tag: if [workflow] has no run of the tag's
commit, it starts one for the tag, as Build starten in App Store Connect
would. Xcode Cloud numbers it as the next build either way, the number the tag
was given.

Xcode Cloud's list of tags can be out of date: it didn't have
beta-v0.13.1+349 40 minutes after it was pushed. Then this starts the build
for main instead, if that's still at the tag's commit. The workflows' manual
start conditions have to allow the branch main for it, besides any tag.

Env: ASC_ISSUER_ID, ASC_KEY_ID, ASC_PRIVATE_KEY (contents of the .p8 file),
GITHUB_REPOSITORY.
Usage: start_xcode_cloud.py <bundle id> <workflow name> <tag> <commit sha>
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.error
import urllib.request

from next_build_number import API, TIMEOUT, get, token


MAIN = "refs/heads/main"


def pages(url: str, auth: str):
    """Every item of a paged list."""
    while url:
        page = get(url, auth)
        yield from page["data"]
        url = page.get("links", {}).get("next")


def post(path: str, body: dict, auth: str) -> dict:
    """POST once: a retry could start a second build."""
    request = urllib.request.Request(
        API + path,
        data=json.dumps(body).encode(),
        method="POST",
        headers={"Authorization": f"Bearer {auth}", "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        # Apple says why in the body, e.g. a start condition refusing it.
        sys.exit(f"App Store Connect refused it ({error.code}): {error.read().decode()}")


def find_workflow(product_id: str, name: str, auth: str) -> str:
    names = []
    for workflow in pages(f"/v1/ciProducts/{product_id}/workflows?limit=200", auth):
        names.append(workflow["attributes"].get("name"))
        if names[-1] == name:
            return workflow["id"]
    sys.exit(f"No Xcode Cloud workflow named {name!r}; there are {names}")


def has_run_of(workflow_id: str, commit: str, auth: str) -> bool:
    url = (
        f"/v1/ciWorkflows/{workflow_id}/buildRuns?limit=200"
        "&fields[ciBuildRuns]=number,sourceCommit"
    )
    for run in pages(url, auth):
        source = run["attributes"].get("sourceCommit") or {}
        if source.get("commitSha") == commit:
            print(f"Xcode Cloud started it by itself, as build {run['attributes'].get('number')}")
            return True
    return False


def find_reference(product_id: str, wanted: str, auth: str) -> str | None:
    """The id of a branch or tag, by its full name (refs/...), if it's known."""
    repository = get(f"/v1/ciProducts/{product_id}/primaryRepositories", auth)["data"][0]
    for reference in pages(f"/v1/scmRepositories/{repository['id']}/gitReferences?limit=200", auth):
        if reference["attributes"].get("canonicalName") == wanted:
            return reference["id"]
    return None


def main_is_at(commit: str) -> bool:
    """Whether GitHub's main is at [commit] now."""
    url = f"https://github.com/{os.environ['GITHUB_REPOSITORY']}"
    found = subprocess.run(
        ["git", "ls-remote", url, MAIN],
        check=True, capture_output=True, text=True, timeout=TIMEOUT,
    ).stdout.split()
    return bool(found) and found[0] == commit


def check_commit(run_id: str, commit: str, auth: str) -> None:
    """Fail if the run is of another commit: Xcode Cloud's main may be old too."""
    for _ in range(6):
        attributes = get(f"/v1/ciBuildRuns/{run_id}", auth)["data"]["attributes"]
        sha = (attributes.get("sourceCommit") or {}).get("commitSha")
        if sha == commit:
            return
        if sha:
            sys.exit(
                f"Xcode Cloud is building {sha[:7]}, an older main, not {commit[:7]}: "
                f"cancel build {attributes.get('number')} in App Store Connect"
            )
        time.sleep(10)
    print("::warning::Xcode Cloud hasn't said which commit it's building; check it's " + commit[:7])


def main() -> None:
    bundle_id, workflow_name, tag, commit = sys.argv[1:5]
    auth = token()

    apps = get(f"/v1/apps?filter[bundleId]={urllib.parse.quote(bundle_id)}", auth)
    product_id = get(f"/v1/apps/{apps['data'][0]['id']}/ciProduct", auth)["data"]["id"]
    workflow_id = find_workflow(product_id, workflow_name, auth)

    if has_run_of(workflow_id, commit, auth):
        return

    # Apple may take a moment to see the new tag.
    reference_id = None
    for _ in range(6):
        reference_id = find_reference(product_id, f"refs/tags/{tag}", auth)
        if reference_id:
            break
        time.sleep(30)
    from_main = not reference_id
    if from_main:
        unknown = f"Xcode Cloud doesn't know the tag {tag}"
        if not main_is_at(commit):
            sys.exit(f"{unknown}, and main has moved on; start {workflow_name} for it in App Store Connect later")
        reference_id = find_reference(product_id, MAIN, auth)
        if not reference_id:
            sys.exit(f"{unknown}, or main; check its connection to GitHub in App Store Connect")
        print(f"::warning::{unknown}: building main, which is at the same commit")

    # Checked again just before, as it may have started meanwhile.
    if has_run_of(workflow_id, commit, auth):
        return
    run = post(
        "/v1/ciBuildRuns",
        {
            "data": {
                "type": "ciBuildRuns",
                "relationships": {
                    "workflow": {"data": {"type": "ciWorkflows", "id": workflow_id}},
                    "sourceBranchOrTag": {"data": {"type": "scmGitReferences", "id": reference_id}},
                },
            }
        },
        auth,
    )
    print(
        f"::notice::Xcode Cloud hadn't started {workflow_name} for {tag}: started it, "
        f"as build {run['data']['attributes'].get('number')}"
    )
    if from_main:
        check_commit(run["data"]["id"], commit, auth)


if __name__ == "__main__":
    main()
