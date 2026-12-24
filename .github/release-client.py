"""Publish a validated master build only when Thunderstore is behind."""
import json
import os
import re
import subprocess
from pathlib import Path
from urllib.request import Request, urlopen


def version(value):
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", value):
        raise ValueError(f"Invalid version number {value!r}")
    return tuple(map(int, value.split(".")))


def live_version(name):
    if not re.fullmatch(r"[A-Za-z0-9_]+", name):
        raise ValueError("Invalid package name")
    url = f"https://thunderstore.io/api/experimental/package/ChocolateCookies/{name}/"
    request = Request(url, headers={"User-Agent": f"{name}/GitHub-Actions", "Cache-Control": "no-cache"})
    # CookiesClient is an existing package. A failed lookup must never imply a new release.
    with urlopen(request, timeout=20) as response:
        package = json.load(response)
    if package["full_name"] != f"ChocolateCookies-{name}":
        raise ValueError("Unexpected Thunderstore package")
    return package["latest"]["version_number"]


def release_requested():
    if os.environ["GITHUB_REF"] != "refs/heads/master":
        return False
    event = os.environ["GITHUB_EVENT_NAME"]
    requested = os.environ.get("PUBLISH_VERSION", "").strip()
    if event != "push" and not (event == "workflow_dispatch" and requested):
        return False

    manifest = json.loads(Path("CookiesClient/manifest.json").read_text(encoding="utf-8-sig"))
    current = version(manifest["version_number"])
    if event == "workflow_dispatch" and requested != manifest["version_number"]:
        raise ValueError("Enter the exact version from master's manifest.json to publish.")
    if event == "push":
        before = os.environ["BEFORE"]
        if not before or before == "0" * 40:
            return False
        if not re.fullmatch("[a-f0-9]{40}", before):
            raise ValueError("Invalid base commit")
        previous = subprocess.check_output(["git", "show", f"{before}:CookiesClient/manifest.json"])
        if current < version(json.loads(previous)["version_number"]):
            raise ValueError("Refusing a version decrease on master.")

    # A later push at the same version can recover a missed or failed upload.
    published = live_version(manifest["name"])
    print(f"Thunderstore has {published}. This build is {manifest['version_number']}.")
    return current > version(published)


if __name__ == "__main__":
    decision = release_requested()
    if not decision:
        message = "ZIP validated. No newer version selected for release on master."
        print(f"::notice::{message}")
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as summary:
            print("### Validation only", file=summary)
            print(message, file=summary)
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        print(f"publish={str(decision).lower()}", file=output)
