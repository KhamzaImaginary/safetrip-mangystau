#!/usr/bin/env python3
"""Adds what SafeTrip needs to the Android/iOS projects that `flutter create .` generates.

    cd mobile
    flutter create . --platforms=android,ios --project-name safetrip
    python ../tools/patch_platform.py

Android (android/app/build.gradle[.kts]): minSdk at least 23 (needed by serious_python).
Android (android/app/src/main/AndroidManifest.xml):
  INTERNET (release builds lack it by default), ACCESS_FINE/COARSE_LOCATION (GPS, works offline),
  usesCleartextTraffic="true" so the app can reach `python tasks.py serve --lan` over plain HTTP.
iOS (ios/Runner/Info.plist):
  NSLocationWhenInUseUsageDescription, NSAppTransportSecurity/NSAllowsLocalNetworking.

Safe to run more than once. Standard library only.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ANDROID_PERMS = ["android.permission.INTERNET", "android.permission.ACCESS_FINE_LOCATION",
                 "android.permission.ACCESS_COARSE_LOCATION"]
LOCATION_TEXT = "SafeTrip shows your position on the offline map and puts it into the SOS message."


def patch_android(text: str) -> str:
    for perm in ANDROID_PERMS:
        if perm not in text:
            text = re.sub(r"(<manifest\b[^>]*>)", rf'\1\n    <uses-permission android:name="{perm}"/>', text, count=1)
    if "usesCleartextTraffic" not in text:
        text = re.sub(r"<application\b", '<application\n        android:usesCleartextTraffic="true"', text, count=1)
    return text


def patch_gradle(text: str) -> str:
    """minSdk >= 23. Handles the Kotlin DSL (build.gradle.kts) and Groovy (build.gradle) templates."""
    if "SAFETRIP_MIN_SDK" in text:
        return text
    text, n = re.subn(r"minSdk\s*=\s*flutter\.minSdkVersion",
                      "minSdk = maxOf(flutter.minSdkVersion, 23) // SAFETRIP_MIN_SDK", text)
    if n == 0:
        text, n = re.subn(r"minSdkVersion\s+flutter\.minSdkVersion",
                          "minSdkVersion Math.max(flutter.minSdkVersion, 23) // SAFETRIP_MIN_SDK", text)
    if n == 0:
        text, n = re.subn(r"(minSdk(?:Version)?\s*=?\s*)(\d+)",
                          lambda m: f"{m.group(1)}{max(int(m.group(2)), 23)} // SAFETRIP_MIN_SDK", text, count=1)
    return text


def patch_plist(text: str) -> str:
    add = ""
    if "NSLocationWhenInUseUsageDescription" not in text:
        add += f"\t<key>NSLocationWhenInUseUsageDescription</key>\n\t<string>{LOCATION_TEXT}</string>\n"
    if "NSAppTransportSecurity" not in text:
        add += ("\t<key>NSAppTransportSecurity</key>\n\t<dict>\n"
                "\t\t<key>NSAllowsLocalNetworking</key>\n\t\t<true/>\n\t</dict>\n")
    if not add:
        return text
    i = text.rfind("</dict>")
    if i < 0:
        raise ValueError("Info.plist: no closing </dict>")
    return text[:i] + add + text[i:]


def main(root: Path) -> int:
    done = 0
    am = root / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
    if am.exists():
        am.write_text(patch_android(am.read_text(encoding="utf-8")), encoding="utf-8")
        print("patched", am)
        done += 1
    for g in (root / "android" / "app" / "build.gradle.kts", root / "android" / "app" / "build.gradle"):
        if g.exists():
            g.write_text(patch_gradle(g.read_text(encoding="utf-8")), encoding="utf-8")
            print("patched", g)
    plist = root / "ios" / "Runner" / "Info.plist"
    if plist.exists():
        plist.write_text(patch_plist(plist.read_text(encoding="utf-8")), encoding="utf-8")
        print("patched", plist)
        done += 1
    if not done:
        print("Nothing to patch: run `flutter create .` inside mobile/ first, then run this from mobile/.",
              file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]) if len(sys.argv) > 1 else Path.cwd()))
