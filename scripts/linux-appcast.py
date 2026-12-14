#!/usr/bin/env python3
"""Adds a release to the Sparkle appcast without macOS, for when no macOS
runner is available. It does what generate_appcast does for one archive:
signs the ZIP with the EdDSA key and puts a new newest item first, embedding
the HTML from sparkle-release-notes.py. It refuses a key that doesn't match
the app's SUPublicEDKey. Check the result on a Mac with verify-appcast.swift
before publishing. docs/UPDATES.md.

    scripts/linux-appcast.py <appcast.xml> <VoiceiQ.app> <archive.zip> <notes.html> \
        <download-prefix> <releases-url> <ed-key-file> > new-appcast.xml
"""

import base64
import email.utils
from datetime import datetime, timezone
import html
import os
import plistlib
import struct
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey


def fail(message):
    sys.exit(f"error: {message}")


def main():
    if len(sys.argv) != 8:
        fail("usage: linux-appcast.py <appcast.xml> <VoiceiQ.app> <archive.zip> <notes.html> <download-prefix> <releases-url> <ed-key-file>")
    appcast_path, app, archive, notes_path, prefix, releases_url, key_path = sys.argv[1:]

    with open(os.path.join(app, "Contents/Info.plist"), "rb") as f:
        info = plistlib.load(f)
    build, version = info["CFBundleVersion"], info["CFBundleShortVersionString"]
    minimum = info.get("LSMinimumSystemVersion") or fail("no LSMinimumSystemVersion")

    with open(os.path.join(app, "Contents/MacOS", info["CFBundleExecutable"]), "rb") as f:
        magic, cputype = struct.unpack("<II", f.read(8))
    if (magic, cputype) != (0xFEEDFACF, 0x0100000C):
        fail("the app binary is not a thin arm64 Mach-O")

    with open(key_path) as f:
        raw = base64.b64decode(f.read().strip())
    if len(raw) not in (32, 64):
        fail(f"the EdDSA key is {len(raw)} bytes, expected 32 or 64")
    key = Ed25519PrivateKey.from_private_bytes(raw[:32])
    public = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    if base64.b64encode(public).decode() != info["SUPublicEDKey"]:
        fail("the EdDSA key does not match the app's SUPublicEDKey")

    with open(archive, "rb") as f:
        data = f.read()
    signature = base64.b64encode(key.sign(data)).decode()

    with open(appcast_path) as f:
        appcast = f.read()
    if f"<sparkle:version>{build}</sparkle:version>" in appcast:
        fail(f"the appcast already lists build {build}")
    with open(notes_path) as f:
        notes = f.read().strip()
    if "]]>" in notes:
        fail("the notes contain ]]>")

    url = prefix + os.path.basename(archive)
    item = f"""<item>
            <title>{html.escape(version)}</title>
            <pubDate>{email.utils.format_datetime(datetime.now(timezone.utc))}</pubDate>
            <link>{html.escape(releases_url)}</link>
            <sparkle:version>{build}</sparkle:version>
            <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>{html.escape(minimum)}</sparkle:minimumSystemVersion>
            <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
            <description><![CDATA[{notes}
]]></description>
            <enclosure url="{html.escape(url)}" length="{len(data)}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
        </item>
        """
    at = appcast.find("<item>")
    if at < 0:
        fail("the appcast has no items")
    sys.stdout.write(appcast[:at] + item + appcast[at:])


if __name__ == "__main__":
    main()
