#!/usr/bin/env python3
"""Validate Mac Photos, requested location and file access in source and the signed archive."""

import argparse
from pathlib import Path
import plistlib
import subprocess

PHOTO_ENTITLEMENT = "com.apple.security.personal-information.photos-library"
EXPORT_ENTITLEMENT = "com.apple.security.files.user-selected.read-write"
LOCATION_ENTITLEMENT = "com.apple.security.personal-information.location"


def problems(entitlements, info, *, signed=False):
    errors = []
    if entitlements.get(PHOTO_ENTITLEMENT) is not True:
        errors.append("Mac Photos Library entitlement must be Boolean true")
    if entitlements.get(LOCATION_ENTITLEMENT) is not True:
        errors.append("Sun and Moon requires the Mac Location entitlement to be Boolean true")
    if signed and entitlements.get(EXPORT_ENTITLEMENT) is not True:
        errors.append("Native Mac exports require read/write access to user-selected files")
    for key in ("NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription"):
        if not isinstance(info.get(key), str) or not info[key].strip():
            errors.append(f"Missing nonempty {key}")
    if signed and (not isinstance(info.get("NSLocationWhenInUseUsageDescription"), str)
                   or not info["NSLocationWhenInUseUsageDescription"].strip()):
        errors.append("Missing nonempty NSLocationWhenInUseUsageDescription")
    return errors


def platform_problems(info, platform):
    """Validate the built product, not just project settings that may be overridden."""
    errors = []
    if platform not in ("ios", "mac"):
        return ["Unknown platform"]
    if platform == "ios":
        if not {1, 2}.issubset(info.get("UIDeviceFamily", [])):
            errors.append("Shipping universal app must support iPhone and iPad")
        required = {"UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft",
                    "UIInterfaceOrientationLandscapeRight", "UIInterfaceOrientationPortraitUpsideDown"}
        if not required.issubset(info.get("UISupportedInterfaceOrientations~ipad", [])):
            errors.append("iPad must support all four interface orientations")
        if info.get("UIRequiresFullScreen") is True:
            errors.append("Do not disable iPad multitasking to hide layout failures")
    if info.get("LSSupportsOpeningDocumentsInPlace") is not True:
        errors.append("Files/Finder imports require open-in-place support")
    formats = {value for item in info.get("CFBundleDocumentTypes", [])
               for value in item.get("LSItemContentTypes", [])}
    if not {"public.json", "public.comma-separated-values-text", "public.html",
            "org.openxmlformats.spreadsheetml.sheet"}.issubset(formats):
        errors.append("All four backup document formats must remain registered")
    locales = set(info.get("CFBundleLocalizations", []))
    if not {"en", "de", "es", "fr", "it", "ja", "ko", "pt", "ru", "uk", "zh-Hans", "fi", "bg"}.issubset(locales):
        errors.append("Every platform must declare all thirteen supported languages")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, help="Signed Mac archive app to verify before upload")
    parser.add_argument("--product", type=Path, help="Built iOS or Mac product, signing not required")
    parser.add_argument("--platform", choices=("ios", "mac"))
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1] / "Mapsake"
    if args.product:
        if not args.platform or args.app:
            parser.error("--product requires --platform and cannot be combined with --app")
        info_path = "Contents/Info.plist" if args.platform == "mac" else "Info.plist"
        errors = platform_problems(plistlib.loads((args.product / info_path).read_bytes()), args.platform)
    elif args.app:
        app = args.app.resolve(strict=True)
        subprocess.run(["codesign", "--verify", "--strict", str(app)], check=True)
        signed = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(app)],
                                check=True, capture_output=True)
        entitlements = plistlib.loads(signed.stdout)
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        errors = problems(entitlements, info, signed=True) + platform_problems(info, "mac")
        if entitlements.get("com.apple.security.app-sandbox") is not True:
            errors.append("Signed Mac app must retain App Sandbox")
        if info.get("CFBundleIdentifier") != "org.example.Mapsake":
            errors.append("Unexpected signed Mac app identifier")
    else:
        entitlements = plistlib.loads((root / "Mapsake/Mapsake.Catalyst.entitlements").read_bytes())
        info = plistlib.loads((root / "Info.plist").read_bytes())
        errors = problems(entitlements, info)
        project = (root / "Mapsake.xcodeproj/project.pbxproj").read_text()
        if project.count('"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]" = Mapsake/Mapsake.Catalyst.entitlements;') != 3:
            errors.append("All three main-app configurations must use Catalyst entitlements")
        if project.count('"ENABLE_USER_SELECTED_FILES[sdk=macosx*]" = readwrite;') != 3:
            errors.append("All three Catalyst configurations must allow user-selected file exports")
    if errors:
        raise SystemExit("Mac capability check failed: " + "; ".join(errors))
    print("Platform capability check passed" + (" (built product)" if args.product else
          " (signed archive)" if args.app else " (source)"))


if __name__ == "__main__":
    main()
