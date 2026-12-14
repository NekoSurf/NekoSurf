#!/usr/bin/env python3
"""Write a GitHub release's title and description from RELEASE_NOTES.md.

Usage: release_page.py <tag> <previous release tag or ""> <commit>
                       <notes file> <title out> <description out>

Run from the repository root, with the previous release's tag fetched.

- The title is "NekoSurf <version> (<build>)", with "beta" for a beta, then
  " - " and the notes' headline: their "# " first line, which is left out
  of the description. Without one, it's the first two feature headings
  (### under "What's new", without their emoji), "+N more" for the rest, or
  "Fixes" for a release with only fixes.
- Pictures in the notes with a path in the repository, like
  ![Saved tab](release_images/saved.png), are shown from <commit> (the one
  the release was made from: the release commit deletes them), at a phone
  screenshot's width; several on one line sit side by side.
- The description ends with how to install or update, and a link to
  everything changed since the previous full release.
"""

import re
import subprocess
import sys
import urllib.parse
from datetime import date

REPO = "NekoSurf/NekoSurf"
GITHUB = f"https://github.com/{REPO}"
TESTFLIGHT = "https://testflight.apple.com/join/ky5bRwMY"
ALTSOURCE = (
    "https://altdirect.app/?url="
    f"https://raw.githubusercontent.com/{REPO}/refs/heads/main/source.json"
)
SHOWN_HEADINGS = 2
PICTURE_WIDTH = 260

tag, previous, commit, notes_path, title_path, body_path = sys.argv[1:7]
match = re.fullmatch(r"(beta-)?v(\d+\.\d+\.\d+)\+(\d+)", tag)
if not match:
    sys.exit(f"Tag {tag} is not like v1.2.3+45 or beta-v1.2.3+45")
beta, version, build = match.groups()

with open(notes_path) as f:
    notes = f.read().strip()

headline = None
first, _, rest = notes.partition("\n")
if re.match(r"#\s", first):
    headline = first.lstrip("#").strip()
    notes = rest.strip()


def headings(notes):
    """The ### titles under "What's new", without the emoji they start with."""
    found, in_new = [], False
    for line in notes.splitlines():
        if line.startswith("## "):
            in_new = "new" in line.lower()
        elif in_new and line.startswith("### "):
            # Emoji, their variation selectors and joiners aren't word characters.
            text = re.sub(r"^[^\w\"'(]+", "", line[4:]).strip()
            if text:
                found.append(text)
    return found


title = f"NekoSurf {version} ({build})" + (" beta" if beta else "")
features = headings(notes)
if headline:
    title += f" - {headline}"
elif features:
    title += " - " + " · ".join(features[:SHOWN_HEADINGS])
    if len(features) > SHOWN_HEADINGS:
        title += f" +{len(features) - SHOWN_HEADINGS} more"
elif re.search(r"^## What's fixed", notes, re.MULTILINE):
    title += " - Fixes"


def picture(m):
    alt, path = m.group(1), m.group(2)
    if re.match(r"[a-z]+:", path):
        return m.group(0)
    url = f"https://raw.githubusercontent.com/{REPO}/{commit}/{urllib.parse.quote(path.lstrip('/'))}"
    alt = alt.replace('"', "&quot;")
    return f'<img src="{url}" alt="{alt}" width="{PICTURE_WIDTH}">'


notes = re.sub(r"!\[([^\]]*)\]\(([^)\s]+)\)", picture, notes)


def asset(name):
    return f"{GITHUB}/releases/download/{urllib.parse.quote(tag)}/{name}"


body = [notes, "", "## 📲 How to install or update", ""]
if beta:
    body += [
        "> [!NOTE]",
        "> This is a beta: it's on TestFlight and below, but the app doesn't "
        "offer it as an update and AltStore doesn't list it.",
        "",
    ]
body += [
    "**iPhone**",
    "",
    f"- **TestFlight.** Join the [NekoSurf beta]({TESTFLIGHT}) and TestFlight "
    "keeps the app up to date. A new build shows up there once Apple has "
    "looked at it, often a day or two after it's on GitHub.",
]
if not beta:
    body.append(
        "- **AltStore, SideStore, Feather or LiveContainer.** "
        f"Add the [NekoSurf source]({ALTSOURCE}) and it offers each update."
    )
body += [
    f"- **Sideloading.** Install [Runner.ipa]({asset('Runner.ipa')}) over the "
    "version you have.",
    "",
    "**Android**",
    "",
    f"- Download [app-arm64-v8a-release.apk]({asset('app-arm64-v8a-release.apk')}) "
    "for most phones and open it to install over the version you have; your "
    "boards, saves and settings stay. Older 32-bit phones take "
    f"[armeabi-v7a]({asset('app-armeabi-v7a-release.apk')}), emulators and "
    f"Chromebooks [x86_64]({asset('app-x86_64-release.apk')}).",
    "",
    "NekoSurf tells you when there's a newer version.",
]


def released_on(tag):
    try:
        day = subprocess.run(
            ["git", "log", "-1", "--format=%cs", tag],
            capture_output=True, text=True, check=True,
        ).stdout.strip()
        d = date.fromisoformat(day)
    except (subprocess.CalledProcessError, ValueError):
        return tag
    return f"{d:%B} {d.day}" + ("" if d.year == date.today().year else f", {d.year}")


if previous:
    compare = f"{urllib.parse.quote(previous)}...{urllib.parse.quote(tag)}"
    body += ["", f"[All changes since {released_on(previous)}]({GITHUB}/compare/{compare})"]

with open(title_path, "w") as f:
    f.write(title + "\n")
with open(body_path, "w") as f:
    f.write("\n".join(body) + "\n")
