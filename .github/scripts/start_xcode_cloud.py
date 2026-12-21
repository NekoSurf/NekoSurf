#!/usr/bin/env python3
"""Start Xcode Cloud's build of a release's tag, unless it's built already.

Xcode Cloud used to start when GitHub told it of a new tag, but it missed
that for beta-v0.13.1+346, leaving the release off TestFlight; its workflows
now only start on tags beginning with never-. Prepare Release runs this once
the tag is pushed, and Start Xcode Cloud build for any tag: if [workflow] has
no run of the tag's commit, it starts one for the tag, as Build starten in
App Store Connect would. Xcode Cloud numbers it as the
next build either way, the number the tag was given.

Env: ASC_ISSUER_ID, ASC_KEY_ID, ASC_PRIVATE_KEY (contents of the .p8 file).
Usage: start_xcode_cloud.py <bundle id> <workflow name> <tag> <commit sha>
"""

from __future__ import annotations

import json
import sys
import time
import urllib.parse
import urllib.error
import urllib.request

from next_build_number import API, TIMEOUT, get, token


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


def find_tag(product_id: str, tag: str, auth: str) -> str | None:
    repository = get(f"/v1/ciProducts/{product_id}/primaryRepositories", auth)["data"][0]
    wanted = f"refs/tags/{tag}"
    for reference in pages(f"/v1/scmRepositories/{repository['id']}/gitReferences?limit=200", auth):
        if reference["attributes"].get("canonicalName") == wanted:
            return reference["id"]
    return None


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
        reference_id = find_tag(product_id, tag, auth)
        if reference_id:
            break
        time.sleep(30)
    if not reference_id:
        sys.exit(f"Xcode Cloud doesn't know the tag {tag}; start {workflow_name} for it in App Store Connect")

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


if __name__ == "__main__":
    main()
