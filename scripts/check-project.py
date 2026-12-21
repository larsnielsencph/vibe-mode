#!/usr/bin/env python3
"""Check source coverage and build policy. Behavioral tests run in VibeModeTests."""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
ERRORS: list[str] = []


def error(msg: str) -> None:
    ERRORS.append(msg)


def check_layout() -> None:
    required = [
        "VibeMode.xcodeproj/project.pbxproj",
        "VibeMode.xcodeproj/xcshareddata/xcschemes/VibeMode.xcscheme",
        "VibeMode/Info.plist",
        "VibeMode/VibeMode.entitlements",
        "README.md",
        "INSTALL-DA.md",
        "scripts/emergency-restore-sleep.sh",
        "scripts/install-passwordless-pmset.sh",
    ]
    for rel in required:
        if not (ROOT / rel).is_file():
            error(f"missing {rel}")

    swift = sorted((ROOT / "VibeMode").glob("*.swift"))
    if len(swift) < 10:
        error(f"expected >= 10 Swift files, found {len(swift)}")

    pbx = (ROOT / "VibeMode.xcodeproj/project.pbxproj").read_text()
    if "marquee" in pbx:
        error("pbxproj contains stray token 'marquee'")
    if "dk.lars.vibemode" not in pbx:
        error("bundle id missing from pbxproj")
    if "MACOSX_DEPLOYMENT_TARGET = 14.0" not in pbx:
        error("deployment target is not 14.0")
    if "ENABLE_APP_SANDBOX = NO" not in pbx:
        error("sandbox must be off")
    if "ARCHS = arm64" not in pbx:
        error("ARCHS must be arm64")

    if "SWIFT_VERSION = 6.0;" not in pbx or "SWIFT_VERSION = 5" in pbx:
        error("Use Swift 6 for all configurations")
    if "VibeModeTests.xctest" not in pbx:
        error("Missing unit test target")

    for path in swift:
        if path.name != "VibeModeApp.swift" and f"{path.name} in Tests" not in pbx:
            error(f"{path.name} is missing from the unhosted tests")
        if path.name not in pbx:
            error(f"{path.name} is not in project.pbxproj")
        if pbx.count(f"{path.name} in Sources") < 1:
            error(f"{path.name} is not in the Sources build phase")


def check_no_force_kill() -> None:
    for path in (ROOT / "VibeMode").glob("*.swift"):
        text = path.read_text()
        if re.search(r"\.forceTerminate\s*\(", text):
            error(f"{path.name} uses forceTerminate. Only graceful quit is allowed")
        if re.search(r"kill\s*-9", text):
            error(f"{path.name} uses kill -9")


def main() -> int:
    check_layout()
    check_no_force_kill()
    if ERRORS:
        print("FAIL")
        for item in ERRORS:
            print(" -", item)
        return 1
    print("OK - project layout and build policy")
    return 0


if __name__ == "__main__":
    sys.exit(main())
