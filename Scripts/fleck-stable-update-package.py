#!/usr/bin/env python3
import argparse
import base64
import binascii
import hashlib
import json
import os
from datetime import datetime
from pathlib import Path
import plistlib
import re
import runpy
import subprocess
import tempfile
import uuid
import zipfile


SCRIPTS = Path(__file__).resolve().parent
IDENTITY = runpy.run_path(str(SCRIPTS / "fleck-build-identity.py"))
FEED_URL = "https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml"
ASSET_ROOT = "https://github.com/elevatesoft/Fleck/releases/download"
BUNDLE_ID = "com.harryjin.fleck"
SPARKLE_INSTALL_NAME = "@executable_path/../Frameworks/Sparkle.framework/Versions/B/Sparkle"
POLICY = {
    "SURequireSignedFeed": True,
    "SUVerifyUpdateBeforeExtraction": True,
    "SUSignedFeedFailureExpirationInterval": 0,
    "SUEnableAutomaticChecks": False,
    "SUAutomaticallyUpdate": False,
    "SUAllowsAutomaticUpdates": False,
    "SUEnableSystemProfiling": False,
    "SUEnableJavaScript": False,
    "SUShowReleaseNotes": False,
}
PRIVATE_FIELDS = {
    "FleckBaselineManifestSHA256", "FleckBaselineRecordID", "FleckBaselineRegistryStatus",
    "FleckInputBuildID", "FleckInputManifestSHA256", "FleckInputReceiptID",
    "FleckInputReceiptSHA256", "SUPublicDSAKey", "SUPublicDSAKeyFile",
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()


def signing_configuration(public_key, team_id):
    try:
        decoded = base64.b64decode(public_key, validate=True)
    except (ValueError, binascii.Error):
        decoded = b""
    require(
        len(decoded) == 32 and base64.b64encode(decoded).decode() == public_key,
        "an approved canonical Sparkle Ed25519 public key is required",
    )
    require(re.fullmatch(r"[A-Z0-9]{10}", team_id), "an approved Developer ID Team ID is required")


def stable_stamp(version, source, tree, number, build_id, build_date, public_key, team_id):
    signing_configuration(public_key, team_id)
    require(
        re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", version)
        and all(int(part) <= 2**64 - 1 for part in version.split(".")),
        "VERSION must be a canonical stable version",
    )
    require(all(re.fullmatch(r"[0-9a-f]{40}", value) for value in (source, tree)),
            "public source commit and tree must be canonical")
    require(str(uuid.UUID(build_id)) == build_id, "allocate a canonical lowercase build UUID")
    require(datetime.strptime(build_date, "%Y-%m-%dT%H:%M:%SZ").strftime("%Y-%m-%dT%H:%M:%SZ")
            == build_date, "build date must be canonical UTC")
    require(1 <= number <= 99_990_000, "build number must be allocated and encodable")
    return {
        **POLICY,
        "SUFeedURL": FEED_URL,
        "SUPublicEDKey": public_key,
        "CFBundleVersion": IDENTITY["bundle_version"](number),
        "CFBundleShortVersionString": version,
        "FleckVersion": version,
        "FleckBuildNumber": str(number),
        "FleckBuildID": build_id,
        "FleckBuildDate": build_date,
        "FleckSourceCommit": source,
        "FleckSourceTree": tree,
        "FleckBuildFlavor": "public-stable",
        "FleckBuildConfiguration": "Release",
        "FleckCandidateStatus": "Public stable release",
        "FleckDevelopmentAccess": False,
    }


def validate_public_plist(info):
    require(info.get("CFBundleIdentifier") == BUNDLE_ID
            and info.get("CFBundleExecutable") == "Fleck"
            and info.get("FleckAppleDictationOnly") is True,
            "expected the canonical Apple Speech-only Fleck bundle")
    require(not PRIVATE_FIELDS.intersection(info), "private build metadata or a legacy key is present")
    require("NSAppTransportSecurity" not in info, "the stable package must use default transport security")


def validate_sparkle_linkage(otool_output):
    dependencies = [
        line.strip().split(" (", 1)[0]
        for line in otool_output.splitlines()[1:]
        if "/Sparkle.framework/" in line
    ]
    require(dependencies == [SPARKLE_INSTALL_NAME],
            "Fleck must link Sparkle directly from its own Contents/Frameworks")


def validate_signed_app(app, expected, team_id):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    validate_public_plist(info)
    require(all(type(info.get(k)) is type(v) and info[k] == v for k, v in expected.items()),
            "signed app does not match the requested public stable stamp")
    contents = app / "Contents"
    executable = contents / "MacOS/Fleck"
    helper = contents / "SharedSupport/fleck-agent"
    sparkle = contents / "Frameworks/Sparkle.framework"
    sparkle_version = sparkle / "Versions/B"
    for binary in (executable, helper):
        require(run("/usr/bin/lipo", "-archs", binary) == "arm64", "expected arm64-only Fleck and helper")
    validate_sparkle_linkage(run("/usr/bin/otool", "-L", executable))
    embedded = plistlib.loads((sparkle_version / "Resources/Info.plist").read_bytes())
    require(embedded.get("CFBundleShortVersionString") == "2.10.0", "unexpected Sparkle framework version")
    requirement = (
        "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
        " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        f' and certificate leaf[subject.OU] = "{team_id}"'
    )
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
    for item in (
        app, helper, sparkle, sparkle_version / "Autoupdate", sparkle_version / "Updater.app",
        sparkle_version / "XPCServices/Downloader.xpc", sparkle_version / "XPCServices/Installer.xpc",
    ):
        run("/usr/bin/codesign", "--verify", "--strict", "-R=" + requirement, item)
        details = run("/usr/bin/codesign", "--display", "--verbose=4", item)
        require(re.search(r"^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*\bruntime\b", details, re.M),
                "every signed component must use hardened runtime")
    run(SCRIPTS / "check-release-size.sh", app)
    run("/usr/bin/xcrun", "stapler", "validate", app)
    run("/usr/sbin/spctl", "--assess", "--type", "execute", app)


def package(app, output, stamp, team_id, name):
    require(output.is_dir() and not output.is_symlink() and output.name == name,
            "output must be the versioned release directory")
    final = output / (name + "-arm64.zip")
    require(not final.exists() and not final.is_symlink(), "refusing to overwrite a versioned ZIP")
    validate_signed_app(app, stamp, team_id)
    with tempfile.TemporaryDirectory(dir=output) as stage:
        stage = Path(stage)
        archive = stage / final.name
        run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", app, archive)
        with zipfile.ZipFile(archive) as zipped:
            names = zipped.namelist()
            require(names and len(names) == len(set(names)) and zipped.testzip() is None
                    and all(n.startswith(app.name + "/") and "\\" not in n and ".." not in n.split("/")
                            for n in names),
                    "ZIP must contain exactly the versioned app and pass CRC validation")
        run("/usr/bin/ditto", "-x", "-k", archive, stage / "extracted")
        validate_signed_app(stage / "extracted" / app.name, stamp, team_id)
        asset_name = final.name.replace(" ", ".")
        digest = hashlib.sha256()
        with archive.open("rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(chunk)
        os.link(archive, final)
        return {
            "assetURL": f'{ASSET_ROOT}/v{stamp["FleckVersion"]}/{asset_name}',
            "buildID": stamp["FleckBuildID"],
            "bundleVersion": stamp["CFBundleVersion"],
            "length": final.stat().st_size,
            "sha256": digest.hexdigest(),
        }


def main():
    parser = argparse.ArgumentParser(description="Stamp and locally package an approved public stable app.")
    parser.add_argument("mode", choices=("stamp", "package"))
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--public-key", required=True)
    parser.add_argument("--team-id", required=True)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--build-number", type=int, required=True)
    parser.add_argument("--build-id", required=True)
    parser.add_argument("--build-date", required=True)
    args = parser.parse_args()

    signing_configuration(args.public_key, args.team_id)
    repo = SCRIPTS.parent
    head = run("git", "-C", repo, "rev-parse", "HEAD")
    public_main = run("git", "-C", repo, "rev-parse", "refs/remotes/origin/main")
    require(head == public_main == args.source_commit and not run("git", "-C", repo, "status", "--porcelain"),
            "use the clean, reviewed public main commit")
    require(run("git", "-C", repo, "remote", "get-url", "origin") in {
        "https://github.com/elevatesoft/Fleck.git", "https://github.com/elevatesoft/fleck.git",
        "git@github.com:elevatesoft/Fleck.git", "git@github.com:elevatesoft/fleck.git",
    }, "origin must be the canonical public repository")
    tree = run("git", "-C", repo, "rev-parse", "HEAD^{tree}")
    version, _ = IDENTITY["product_version"](repo)
    expected = stable_stamp(version, head, tree, args.build_number, args.build_id,
                            args.build_date, args.public_key, args.team_id)
    name = f"Fleck {version} Build {args.build_number}"
    app = args.app
    require(app.is_dir() and not app.is_symlink() and app.name == name + ".app",
            "use a fresh, versioned stage app")
    if args.mode == "stamp":
        plist = app / "Contents/Info.plist"
        require(not plist.is_symlink() and not (app / "Contents/_CodeSignature").exists(),
                "stamp only an unsigned staged app")
        info = plistlib.loads(plist.read_bytes())
        validate_public_plist(info)
        require(not any(key in info for key in ("SUFeedURL", "SUPublicEDKey", "FleckBuildFlavor",
                                               "FleckDevelopmentAccess")),
                "refusing to restamp a development, private, or preconfigured app")
        require(all(type(info.get(k)) is type(v) and info[k] == v for k, v in POLICY.items()),
                "staged app does not use the required Sparkle defaults")
        plist.write_bytes(plistlib.dumps({**info, **expected}))
    else:
        require(args.output is not None, "--output is required for packaging")
        print(json.dumps(package(app, args.output, expected, args.team_id, name), sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"error: {error}") from None
