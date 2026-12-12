#!/usr/bin/env python3
"""Check version inputs in CI and bind a signed build to its source revision."""

import argparse
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parents[1]


def version(file):
    with file.open("rb") as stream:
        info = plistlib.load(stream)
    result = {"version": info.get("CFBundleShortVersionString"), "build": info.get("CFBundleVersion")}
    if not all(isinstance(value, str) and value for value in result.values()):
        raise ValueError(f"Missing version or build in {file}")
    return result


def check_sources(root):
    host = version(root / "Resources/Info.plist")
    if version(root / "WidgetExtension/Info.plist") != host:
        raise ValueError("Host and widget version or build mismatch")
    subprocess.run([str(root / "scripts/sync-legal.sh"), "--check"], check=True)
    return host


def revision(root):
    def git(*args):
        return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()

    if git("status", "--porcelain", "--untracked-files=normal"):
        raise ValueError("A release requires a clean source revision")
    return git("rev-parse", "--verify", "HEAD")


def check_bundled_documents(app, root):
    bundle = app / "Contents/Resources/Notchlight_Notchlight.bundle"
    legal = bundle / "Contents/Resources/Legal"
    if not legal.is_dir():
        legal = bundle / "Legal"
    for name in ("LICENSE", "TERMS.md", "PRIVACY.md", "THIRD_PARTY_NOTICES.md"):
        if (legal / name).read_bytes() != (root / name).read_bytes():
            raise ValueError(f"Stale packaged document {name}")


def package_identity(app, expected, commit):
    contents = app / "Contents"
    widget = contents / "PlugIns/NotchlightWidgets.appex/Contents"
    host_version = version(contents / "Info.plist")
    widget_version = version(widget / "Info.plist")
    if expected != host_version or expected != widget_version:
        raise ValueError("Packaged app or widget differs from source version")
    with (contents / "Info.plist").open("rb") as stream:
        if plistlib.load(stream).get("NotchlightSourceRevision") != commit:
            raise ValueError("Packaged revision differs from checkout")
    binary = contents / "MacOS/Notchlight"
    output = subprocess.check_output(["xcrun", "dwarfdump", "--uuid", str(binary)], text=True)
    images = {arch: str(uuid.UUID(value)).upper() for value, arch in
              re.findall(r"^UUID: (\S+) \(([^)]+)\)", output, re.MULTILINE)}
    if not images:
        raise ValueError("Packaged app has no Mach-O UUID")
    return {"revision": commit, "host": host_version, "widget": widget_version, "executableUUIDs": images}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, help="Check packaged artifacts and print a JSON manifest")
    args = parser.parse_args()
    expected = check_sources(ROOT)
    if args.app:
        check_bundled_documents(args.app, ROOT)
        print(json.dumps(package_identity(args.app, expected, revision(ROOT)), indent=2, sort_keys=True))
    else:
        print(f"Host and widget agree on {expected['version']} ({expected['build']})")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        sys.exit(f"Release check failed. {error}")
