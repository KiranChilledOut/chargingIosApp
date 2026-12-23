#!/usr/bin/env python3
"""Checks an NL Lens build before it goes to the App Store.

    Scripts/check-store-build.py path/to/NLLens.app
    Scripts/check-store-build.py ~/Library/Developer/Xcode/Archives/.../NLLens.xcarchive

Two kinds of mistake are caught here rather than by App Review or, worse, by
someone else: a build with a key or a key screen in it, and a build missing
something Apple requires.
"""

import plistlib
import re
import sys
from pathlib import Path

# The developer's own screens and the simulator's stand-in answers. Compiled
# out of a store build, so their text cannot be in one.
OWNER_ONLY = [b"Nebius API key", b"Tavily API key", b"nebius-api-key", b"tavily-api-key", b"demo.invalid", b"NL12-DEMO"]
# What keys look like: Tavily's, a JSON web token (Nebius), a long bearer.
KEYS = [rb"tvly-[A-Za-z0-9_-]{16,}", rb"eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{10,}", rb"[Bb]earer [A-Za-z0-9._-]{24,}"]

problems = []


def expect(condition, problem):
    if not condition:
        problems.append(problem)


def info(bundle):
    with open(bundle / "Info.plist", "rb") as file:
        return plistlib.load(file)


def find_app(path):
    if path.suffix == ".xcarchive":
        return next((path / "Products" / "Applications").glob("*.app"))
    return path


def main(argument):
    app = find_app(Path(argument).expanduser())
    plugin = app / "PlugIns" / "NLLensTranslate.appex"
    main_info = info(app)
    expect(plugin.is_dir(), "The share-sheet extension is not inside the app.")
    plugin_info = info(plugin) if plugin.is_dir() else {}

    identifier = main_info.get("CFBundleIdentifier", "")
    expect(identifier and "$(" not in identifier, "The app has no bundle identifier.")
    expect(plugin_info.get("CFBundleIdentifier") == f"{identifier}.translate", "The extension's id does not follow the app's.")
    for key in ("CFBundleShortVersionString", "CFBundleVersion", "NLLensAppGroup", "NLLensRelayHost"):
        expect(main_info.get(key) and main_info.get(key) == plugin_info.get(key), f"{key} is empty, or differs between the app and the extension.")
    expect("/" not in main_info.get("NLLensRelayHost", "/"), "NLLensRelayHost should be an address without https:// or a path.")
    expect(main_info.get("ITSAppUsesNonExemptEncryption") is False, "The encryption question is not answered in Info.plist.")
    expect(main_info.get("NSCameraUsageDescription"), "No reason is given for using the camera.")
    expect(main_info.get("UIDeviceFamily") == [1], "The app claims to be made for iPad, which needs iPad screenshots and layouts.")
    expect(main_info.get("LSSupportsOpeningDocumentsInPlace") is False, "How shared pictures are opened is not declared.")
    icon = main_info.get("CFBundleIcons", {}).get("CFBundlePrimaryIcon", {})
    expect(icon.get("CFBundleIconName") == "AppIcon", "The app has no icon.")

    extension = plugin_info.get("NSExtension", {})
    expect(extension.get("NSExtensionPointIdentifier") == "com.apple.ui-services", "The extension is not a share-sheet action.")
    expect(extension.get("NSExtensionActionWantsFullScreenPresentation") is True, "The extension would not open full screen.")

    for bundle in (app, plugin):
        manifest = bundle / "PrivacyInfo.xcprivacy"
        expect(manifest.is_file(), f"{bundle.name} has no privacy manifest.")
        if manifest.is_file():
            with open(manifest, "rb") as file:
                expect(plistlib.load(file).get("NSPrivacyTracking") is False, f"{bundle.name} says it tracks people.")

    looked = 0
    for path in app.rglob("*"):
        if not path.is_file() or path.is_symlink():
            continue
        data = path.read_bytes()
        looked += 1
        name = path.relative_to(app)
        for text in OWNER_ONLY:
            expect(text not in data, f"{name} contains {text.decode()!r}: this is a developer build, not one for the store.")
        for pattern in KEYS:
            expect(not re.search(pattern, data), f"{name} contains something that looks like an API key.")

    if problems:
        print("NOT ready for the App Store:")
        for problem in problems:
            print(f"  - {problem}")
        return 1
    print(f"Ready: {identifier} {main_info['CFBundleShortVersionString']} ({main_info['CFBundleVersion']}), {looked} files, no keys, no key screens.")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
