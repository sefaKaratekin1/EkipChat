#!/usr/bin/env python3
"""Ensure Xcode project uses IPHONEOS_DEPLOYMENT_TARGET = 16.0."""
from pathlib import Path
import re


def main() -> None:
    pbx = Path("ios/Runner.xcodeproj/project.pbxproj")
    if not pbx.exists():
        print("project.pbxproj not found, skipping")
        return

    text = pbx.read_text(encoding="utf-8")
    text = re.sub(
        r"IPHONEOS_DEPLOYMENT_TARGET = \d+(?:\.\d+)?;",
        "IPHONEOS_DEPLOYMENT_TARGET = 16.0;",
        text,
    )
    pbx.write_text(text, encoding="utf-8")
    print(f"Patched {pbx}")


if __name__ == "__main__":
    main()
