import sys

from conftest import REPO

sys.path.insert(0, str(REPO / "tools"))
from patch_platform import patch_android, patch_gradle, patch_plist  # noqa: E402

MANIFEST = """<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application
        android:label="safetrip"
        android:icon="@mipmap/ic_launcher">
    </application>
</manifest>
"""
PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
\t<key>CFBundleName</key>
\t<string>safetrip</string>
</dict>
</plist>
"""


def test_android_patch_is_idempotent():
    once = patch_android(MANIFEST)
    assert patch_android(once) == once
    for p in ("INTERNET", "ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION"):
        assert once.count(f"android.permission.{p}") == 1
    assert 'android:usesCleartextTraffic="true"' in once
    assert once.index("uses-permission") < once.index("<application")


def test_plist_patch_is_idempotent():
    once = patch_plist(PLIST)
    assert patch_plist(once) == once
    assert "NSLocationWhenInUseUsageDescription" in once and "NSAllowsLocalNetworking" in once
    assert once.rstrip().endswith("</plist>")


def test_gradle_min_sdk_23():
    kts = 'defaultConfig {\n        minSdk = flutter.minSdkVersion\n    }'
    once = patch_gradle(kts)
    assert "maxOf(flutter.minSdkVersion, 23)" in once and patch_gradle(once) == once
    groovy = "minSdkVersion flutter.minSdkVersion"
    assert "Math.max(flutter.minSdkVersion, 23)" in patch_gradle(groovy)
    assert "minSdk = 23" in patch_gradle("minSdk = 21") and "minSdk = 26" in patch_gradle("minSdk = 26")
