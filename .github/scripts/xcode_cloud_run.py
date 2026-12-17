#!/usr/bin/env python3
"""Warn if Xcode Cloud's build with a release's number is of another commit.

TestFlight shows Xcode Cloud's own build numbers; Prepare Release predicts
them for the tag. When a run is skipped, they drift apart, and the build
with the release's number is a different release (or none), so waiting for
it to reach testers is pointless. Always exits 0: it only explains.

Env: ASC_ISSUER_ID, ASC_KEY_ID, ASC_PRIVATE_KEY (contents of the .p8 file).
Usage: xcode_cloud_run.py <bundle id> <build number> <release commit sha>
"""

import sys
import urllib.parse

from next_build_number import get, token


def main() -> None:
    bundle_id, build_number, commit = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    auth = token()

    apps = get(f"/v1/apps?filter[bundleId]={urllib.parse.quote(bundle_id)}", auth)
    app_id = apps["data"][0]["id"]
    product = get(f"/v1/apps/{app_id}/ciProduct", auth)["data"]

    runs = {}
    url = (
        f"/v1/ciProducts/{product['id']}/buildRuns?limit=200"
        "&fields[ciBuildRuns]=number,sourceCommit"
    )
    while url:
        page = get(url, auth)
        for run in page["data"]:
            attributes = run["attributes"]
            sha = (attributes.get("sourceCommit") or {}).get("commitSha") or ""
            runs.setdefault(sha, []).append(attributes.get("number"))
        url = page.get("links", {}).get("next")

    numbers = runs.get(commit, [])
    if build_number in numbers:
        print(f"Xcode Cloud built this release as build {build_number}")
    elif numbers:
        print(
            f"::warning::Xcode Cloud built this release as build "
            f"{', '.join(map(str, numbers))}, not {build_number}: the build "
            f"numbers have drifted apart, and TestFlight's build {build_number} "
            "is another release. Set Xcode Cloud's Next Build Number above the "
            "last tag's (App Store Connect → Xcode Cloud → Settings → Build "
            "Number) before the next release."
        )
    else:
        print(
            f"::warning::Xcode Cloud hasn't built this release's commit "
            f"({commit[:7]}) yet, or skipped it."
        )


if __name__ == "__main__":
    main()
