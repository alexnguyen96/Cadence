"""Writes the app repository that FlareStore, AltStore and similar apps read.

    python3 tool/app_repo.py Cadence.ipa --repo owner/name --tag v1.0.1 \\
        --notes notes.txt [--previous apps.json] > apps.json

The format is described at https://faq.altstore.io/developers/make-a-source.
The version is read from the IPA, because the stores compare the two.
"""

import argparse
import json
import os
import plistlib
import sys
import zipfile
from datetime import datetime, timezone

KEPT = 10
ICON = "ios/Runner/Assets.xcassets/AppIcon.appiconset/light.png"
ABOUT = (
    "Books, audiobooks and podcasts from your own BookOrbit and Audiobookshelf "
    "servers. A reader with pages that curl, a player in a single colour, and "
    "podcasts without the ads."
)


def info_of(ipa):
    with zipfile.ZipFile(ipa) as archive:
        name = next(
            n
            for n in archive.namelist()
            if n.count("/") == 2 and n.endswith(".app/Info.plist")
        )
        return plistlib.loads(archive.read(name))


def versions_before(path, site, bundle):
    """The builds already published. A first release has none.

    Their links get the repository's present name, in case it was renamed.
    """
    if not path or not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as file:
        app = json.load(file)["apps"][0]
    # Builds with another ID are another app, which this one cannot replace.
    if app["bundleIdentifier"] != bundle:
        return []
    versions = app["versions"]
    for version in versions:
        release = version["downloadURL"].split("/releases/download/")[1]
        version["downloadURL"] = f"{site}/releases/download/{release}"
    return versions


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("ipa")
    parser.add_argument("--repo", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--notes", required=True)
    parser.add_argument("--previous")
    args = parser.parse_args()

    info = info_of(args.ipa)
    site = f"https://github.com/{args.repo}"
    icon = f"https://raw.githubusercontent.com/{args.repo}/{args.tag}/{ICON}"
    with open(args.notes, encoding="utf-8") as file:
        notes = file.read().strip()
    version = {
        "version": info["CFBundleShortVersionString"],
        "buildVersion": info["CFBundleVersion"],
        "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": notes,
        "downloadURL": f"{site}/releases/download/{args.tag}/{os.path.basename(args.ipa)}",
        "size": os.path.getsize(args.ipa),
        "minOSVersion": info["MinimumOSVersion"],
    }
    older = [
        v
        for v in versions_before(args.previous, site, info["CFBundleIdentifier"])
        if v["version"] != version["version"]
    ]
    app = {
        "name": info["CFBundleDisplayName"],
        "bundleIdentifier": info["CFBundleIdentifier"],
        "developerName": "Cadence",
        "subtitle": "Books, audiobooks and podcasts",
        "localizedDescription": ABOUT,
        "iconURL": icon,
        "tintColor": "#000000",
        "category": "entertainment",
        "screenshots": [],
        # Newest first, which is how the stores find the latest one.
        "versions": [version, *older][:KEPT],
        "appPermissions": {
            "entitlements": [],
            "privacy": {
                key: value
                for key, value in sorted(info.items())
                if key.startswith("NS") and key.endswith("UsageDescription")
            },
        },
        # Older readers look for the latest version here.
        "version": version["version"],
        "versionDate": version["date"],
        "versionDescription": notes,
        "downloadURL": version["downloadURL"],
        "size": version["size"],
    }
    json.dump(
        {
            "name": "Cadence",
            "identifier": f"{info['CFBundleIdentifier']}.repo",
            "sourceURL": f"{site}/releases/latest/download/apps.json",
            "subtitle": "Updates for Cadence",
            "description": ABOUT,
            "iconURL": icon,
            "website": site,
            "tintColor": app["tintColor"],
            "apps": [app],
            "news": [],
        },
        sys.stdout,
        ensure_ascii=False,
        indent=2,
    )
    print()


if __name__ == "__main__":
    main()
