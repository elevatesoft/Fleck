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
import stat
import subprocess
import tempfile
import unicodedata
import uuid
import zipfile


SCRIPTS = Path(__file__).resolve().parent
IDENTITY = runpy.run_path(str(SCRIPTS / "fleck-build-identity.py"))
FEED_URL = "https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml"
ASSET_ROOT = "https://github.com/elevatesoft/Fleck/releases/download"
BUNDLE_ID = "com.harryjin.fleck"
SPARKLE_INSTALL_NAME = "@executable_path/../Frameworks/Sparkle.framework/Versions/B/Sparkle"
SPARKLE_PATH = Path("Contents/Frameworks/Sparkle.framework")
SPARKLE_VERSION = SPARKLE_PATH / "Versions/B"
SPARKLE_LINKS = {
    SPARKLE_PATH / "Versions/Current": "B",
    **{SPARKLE_PATH / name: f"Versions/Current/{name}" for name in (
        "Autoupdate", "Headers", "Modules", "PrivateHeaders", "Resources",
        "Sparkle", "Updater.app", "XPCServices",
    )},
}
AD_HOC_CODE = {
    Path("."): (Path("Contents/MacOS/Fleck"), BUNDLE_ID),
    Path("Contents/SharedSupport/fleck-agent"): (
        Path("Contents/SharedSupport/fleck-agent"), BUNDLE_ID + ".agent"),
    SPARKLE_PATH: (SPARKLE_VERSION / "Sparkle", "org.sparkle-project.Sparkle"),
    SPARKLE_VERSION / "Autoupdate": (SPARKLE_VERSION / "Autoupdate", None),
    SPARKLE_VERSION / "Updater.app": (
        SPARKLE_VERSION / "Updater.app/Contents/MacOS/Updater", "org.sparkle-project.Sparkle.Updater"),
    SPARKLE_VERSION / "XPCServices/Downloader.xpc": (
        SPARKLE_VERSION / "XPCServices/Downloader.xpc/Contents/MacOS/Downloader",
        "org.sparkle-project.DownloaderService"),
    SPARKLE_VERSION / "XPCServices/Installer.xpc": (
        SPARKLE_VERSION / "XPCServices/Installer.xpc/Contents/MacOS/Installer",
        "org.sparkle-project.InstallerLauncher"),
}
CLEANUP_HELPER = Path("Contents/SharedSupport/fleck-cleanup-helper")


def ad_hoc_code(app):
    """The signed code a bundle must hold; the cleanup helper only when the app carries it."""
    if not (app / CLEANUP_HELPER).exists():
        return AD_HOC_CODE
    return {**AD_HOC_CODE, CLEANUP_HELPER: (CLEANUP_HELPER, BUNDLE_ID + ".cleanup-helper")}


MACH_O_MAGICS = {bytes.fromhex(value) for value in (
    "feedface", "cefaedfe", "feedfacf", "cffaedfe",
    "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
)}
NOTES_PATH = Path("Contents/Resources/FleckWhatsNew.json")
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
    "FleckAnalyticsChannel",
}
ANALYTICS_FIELDS = {"FleckPostHogProjectToken", "FleckPostHogRegion"}
CANDIDATE_ANALYTICS_TOKEN = "phc_local_candidate_no_project"
EDITIONS = {"apple-speech": True, "full": False}
EDITION_LABELS = {"apple-speech": "Apple Speech-only", "full": "full-edition"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()


def signing_configuration(public_key, team_id, signing_profile="developer-id"):
    require(signing_profile in ("developer-id", "ad-hoc"), "unknown app signing profile")
    try:
        decoded = base64.b64decode(public_key, validate=True)
    except (ValueError, binascii.Error, TypeError):
        decoded = b""
    require(
        len(decoded) == 32 and base64.b64encode(decoded).decode() == public_key,
        "an approved canonical Sparkle Ed25519 public key is required",
    )
    if signing_profile == "ad-hoc":
        require(team_id is None, "ad-hoc signing cannot accept a Developer ID Team ID")
    else:
        require(team_id and re.fullmatch(r"[A-Z0-9]{10}", team_id), "an approved Developer ID Team ID is required")


def validate_stable_version(version):
    require(
        re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", version)
        and all(int(part) <= 2**64 - 1 for part in version.split(".")),
        "VERSION must be a canonical stable version",
    )


def candidate_base_version(version):
    match = re.fullmatch(r"(\d+\.\d+\.\d+)-beta\.[1-9]\d*", version)
    require(match, "a local candidate VERSION must be X.Y.Z-beta.N")
    validate_stable_version(match.group(1))
    return match.group(1)


def release_summary(version, markdown):
    validate_stable_version(version)
    lines = markdown.splitlines()
    heading = "## In-app summary"
    require(lines.count(heading) == 1, "expected one ## In-app summary in versioned release notes")
    section = []
    for line in lines[lines.index(heading) + 1:]:
        if re.match(r"^#{1,2}(?: |$)", line):
            break
        if line.strip():
            section.append(line)
    require(2 <= len(section) <= 4 and section[0].startswith("### ")
            and all(line.startswith("- ") for line in section[1:]),
            "use a ### headline and one to three - bullets in the in-app summary")
    title, bullets = section[0][4:], [line[2:] for line in section[1:]]
    for text, limit in [(title, 120), *((bullet, 240) for bullet in bullets)]:
        require(0 < len(text) <= limit and text == text.strip()
                and not any(unicodedata.category(char) == "Cc" or char in "<>[]`" for char in text),
                "in-app summary lines must be bounded plain text")
    return {"version": version, "title": title, "bullets": bullets}


def summary_bytes(summary):
    data = (json.dumps(summary, ensure_ascii=False, sort_keys=True) + "\n").encode()
    require(len(data) <= 4096, "in-app summary exceeds the bundled resource limit")
    return data


def write_summary(app, summary):
    resource = app / NOTES_PATH
    require(resource.parent.is_dir() and not resource.parent.is_symlink()
            and not resource.parent.parent.is_symlink()
            and not (app / "Contents/_CodeSignature").exists(),
            "write release notes only to an unsigned stage with a real Resources directory")
    with resource.open("xb") as handle:
        handle.write(summary_bytes(summary))


def validate_summary(app, summary):
    resource = app / NOTES_PATH
    require(resource.is_file() and not resource.is_symlink()
            and resource.read_bytes() == summary_bytes(summary),
            "the signed app has a missing or mismatched in-app summary")


def stable_stamp(version, source, tree, number, build_id, build_date, public_key, team_id,
                 signing_profile="developer-id", *, analytics_token=None, candidate=False):
    signing_configuration(public_key, team_id, signing_profile)
    if candidate:
        candidate_base_version(version)
        analytics_token = CANDIDATE_ANALYTICS_TOKEN
    else:
        validate_stable_version(version)
    require(all(re.fullmatch(r"[0-9a-f]{40}", value) for value in (source, tree)),
            "public source commit and tree must be canonical")
    require(str(uuid.UUID(build_id)) == build_id, "allocate a canonical lowercase build UUID")
    require(datetime.strptime(build_date, "%Y-%m-%dT%H:%M:%SZ").strftime("%Y-%m-%dT%H:%M:%SZ")
            == build_date, "build date must be canonical UTC")
    require(1 <= number <= 99_990_000, "build number must be allocated and encodable")
    analytics = {}
    if analytics_token is not None:
        require(re.fullmatch(r"phc_[A-Za-z0-9_-]+", analytics_token) is not None,
                "FLECK_POSTHOG_PROJECT_TOKEN must be a PostHog project ingestion token")
        analytics = {"FleckPostHogProjectToken": analytics_token, "FleckPostHogRegion": "us"}
    return {
        **POLICY,
        **analytics,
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


def validate_public_plist(info, expected=None, edition="apple-speech"):
    require(edition in EDITIONS, "unknown release edition")
    require(info.get("CFBundleIdentifier") == BUNDLE_ID
            and info.get("CFBundleExecutable") == "Fleck"
            and info.get("FleckAppleDictationOnly") is EDITIONS[edition],
            f"expected the canonical {EDITION_LABELS[edition]} Fleck bundle")
    require(not PRIVATE_FIELDS.intersection(info), "private build metadata or a legacy key is present")
    require(info.get("FleckDevelopmentAccess", False) is False,
            "public stages must not enable development access")
    require("NSAppTransportSecurity" not in info, "the stable package must use default transport security")
    require({k: info[k] for k in ANALYTICS_FIELDS.intersection(info)}
            == {k: expected[k] for k in ANALYTICS_FIELDS.intersection(expected or {})},
            "app telemetry configuration does not match the requested public stable stamp")


def validate_sparkle_linkage(otool_output):
    dependencies = [
        line.strip().split(" (", 1)[0]
        for line in otool_output.splitlines()[1:]
        if "/Sparkle.framework/" in line
    ]
    require(dependencies == [SPARKLE_INSTALL_NAME],
            "Fleck must link Sparkle directly from its own Contents/Frameworks")


def ad_hoc_bundle_manifest(app):
    binaries = {binary for binary, _ in ad_hoc_code(app).values()}
    entries = {}
    pending = [app]
    while pending:
        path = pending.pop()
        relative = path.relative_to(app)
        mode = path.lstat().st_mode
        if stat.S_ISDIR(mode):
            require(relative not in SPARKLE_LINKS, f"expected a Sparkle symlink: {relative}")
            entries[relative] = (mode, None)
            pending.extend(path.iterdir())
        elif stat.S_ISLNK(mode):
            target = os.readlink(path)
            require(target == SPARKLE_LINKS.get(relative) and path.exists(),
                    f"unexpected app bundle symlink: {relative}")
            entries[relative] = (mode, target)
        else:
            require(stat.S_ISREG(mode) and relative not in SPARKLE_LINKS,
                    f"unexpected app bundle entry: {relative}")
            is_code = relative in binaries
            require(mode & 0o111 == (0o111 if is_code else 0),
                    f"unexpected execute permissions: {relative}")
            with path.open("rb") as handle:
                magic = handle.read(4)
                require(is_code == (magic in MACH_O_MAGICS),
                        f"unexpected executable content or missing Mach-O: {relative}")
                digest = hashlib.sha256(magic)
                for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                    digest.update(chunk)
            entries[relative] = (mode, digest.hexdigest())
    require(binaries.issubset(entries) and SPARKLE_LINKS.keys() <= entries.keys(),
            "ad-hoc bundle must contain all expected Fleck and Sparkle code and symlinks")
    return entries


def validate_ad_hoc_signatures(app):
    for item, (binary, identifier) in ad_hoc_code(app).items():
        identity = ["-R=identifier " + json.dumps(identifier)] if identifier is not None else []
        run("/usr/bin/codesign", "--verify", "--strict", "--all-architectures", *identity, app / item)
        architectures = run("/usr/bin/lipo", "-archs", app / binary).split()
        for architecture in architectures:
            details = run("/usr/bin/codesign", "--display", "--verbose=4", "--arch", architecture, app / item)
            require(re.search(r"^Signature=adhoc$", details, re.M)
                    and re.search(r"^TeamIdentifier=not set$", details, re.M)
                    and not re.search(r"^Authority=", details, re.M),
                    f"expected ad-hoc signing with no Team ID: {item} ({architecture})")
        require("arm64" in architectures, f"missing arm64 code: {item}")


def release_size_arguments(edition):
    return ("--edition", edition) if edition != "apple-speech" else ()


def validate_signed_app(app, expected, team_id, signing_profile="developer-id", edition="apple-speech"):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    validate_public_plist(info, expected, edition)
    require(all(type(info.get(k)) is type(v) and info[k] == v for k, v in expected.items()),
            "signed app does not match the requested public stable stamp")
    contents = app / "Contents"
    executable = contents / "MacOS/Fleck"
    helper = contents / "SharedSupport/fleck-agent"
    sparkle = app / SPARKLE_PATH
    sparkle_version = app / SPARKLE_VERSION
    for binary in (executable, helper):
        require(run("/usr/bin/lipo", "-archs", binary) == "arm64", "expected arm64-only Fleck and helper")
    validate_sparkle_linkage(run("/usr/bin/otool", "-L", executable))
    embedded = plistlib.loads((sparkle_version / "Resources/Info.plist").read_bytes())
    require(embedded.get("CFBundleShortVersionString") == "2.10.0", "unexpected Sparkle framework version")
    if signing_profile == "ad-hoc":
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", "--all-architectures", app)
        validate_ad_hoc_signatures(app)
        run(SCRIPTS / "check-release-size.sh", *release_size_arguments(edition), app)
        return
    require(signing_profile == "developer-id", "unknown app signing profile")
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
    run(SCRIPTS / "check-release-size.sh", *release_size_arguments(edition), app)
    run("/usr/bin/xcrun", "stapler", "validate", app)
    run("/usr/sbin/spctl", "--assess", "--type", "execute", app)


def require_no_user_paths(app):
    for path in sorted(app.rglob("*")):
        if path.is_file() and not path.is_symlink():
            require(b"/Users/" not in path.read_bytes(),
                    f"a /Users/ path is left in the app: {path.relative_to(app)}")


def package(app, output, stamp, team_id, name, summary, signing_profile="developer-id", edition="apple-speech"):
    require(output.is_dir() and not output.is_symlink() and output.name == name,
            "output must be the versioned release directory")
    final = output / (name + "-arm64.zip")
    require(not final.exists() and not final.is_symlink(), "refusing to overwrite a versioned ZIP")
    require_no_user_paths(app)
    ad_hoc = signing_profile == "ad-hoc"
    manifest = ad_hoc_bundle_manifest(app) if ad_hoc else None
    validate_signed_app(app, stamp, team_id, signing_profile, edition)
    validate_summary(app, summary)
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
            if ad_hoc:
                archived = {entry.filename: entry for entry in zipped.infolist()}
                expected_entries = {
                    (Path(app.name) / path).as_posix() + ("/" if stat.S_ISDIR(mode) else ""): (mode, value)
                    for path, (mode, value) in manifest.items()
                }
                require(archived.keys() == expected_entries.keys(), "ZIP paths differ from the staged app")
                for path, (mode, value) in expected_entries.items():
                    entry = archived[path]
                    require(entry.create_system == 3 and entry.external_attr >> 16 == mode
                            and (not stat.S_ISLNK(mode) or zipped.read(entry) == os.fsencode(value)),
                            f"ZIP entry differs from the staged app: {path}")
        run("/usr/bin/ditto", "-x", "-k", archive, stage / "extracted")
        extracted = stage / "extracted" / app.name
        if ad_hoc:
            require(ad_hoc_bundle_manifest(extracted) == manifest, "extracted app differs from the staged app")
        validate_signed_app(extracted, stamp, team_id, signing_profile, edition)
        validate_summary(extracted, summary)
        asset_name = final.name.replace(" ", ".")
        digest = hashlib.sha256()
        with archive.open("rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(chunk)
        os.link(archive, final)
        return {
            **({"appCodeSigning": "ad-hoc", "appNotarized": False} if ad_hoc else {}),
            "assetURL": f'{ASSET_ROOT}/v{stamp["FleckVersion"]}/{asset_name}',
            "buildID": stamp["FleckBuildID"],
            "bundleVersion": stamp["CFBundleVersion"],
            "length": final.stat().st_size,
            "sha256": digest.hexdigest(),
            "appcastSummary": {
                "fleck:summaryTitle": summary["title"],
                **{f"fleck:summary{index}": text for index, text in enumerate(summary["bullets"], 1)},
            },
        }


def main():
    parser = argparse.ArgumentParser(
        description="Stamp and locally package an approved public stable app.", allow_abbrev=False)
    parser.add_argument("mode", choices=("stamp", "package", "stamp-notes"))
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--public-key")
    parser.add_argument("--team-id")
    parser.add_argument("--signing-profile", choices=("developer-id", "ad-hoc"), action="append",
                        help="app code signing profile for stamp/package (default: developer-id)")
    parser.add_argument("--edition", choices=tuple(EDITIONS), default="apple-speech",
                        help="release edition to stamp or package (default: apple-speech)")
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--build-number", type=int, required=True)
    parser.add_argument("--build-id")
    parser.add_argument("--build-date")
    parser.add_argument("--local-candidate", action="store_true",
                        help="stamp or package an unpublishable rehearsal from a clean local commit")
    args = parser.parse_args()
    if args.local_candidate and args.mode == "stamp-notes":
        parser.error("stamp-notes has no local candidate mode")

    if args.mode == "stamp-notes":
        if any(value is not None for value in (
            args.public_key, args.team_id, args.signing_profile, args.build_id, args.build_date, args.output
        )):
            parser.error("stamp-notes cannot accept signing, stamp, or package settings")
    else:
        if args.signing_profile and len(args.signing_profile) != 1:
            parser.error("choose exactly one --signing-profile")
        signing_profile = args.signing_profile[0] if args.signing_profile else "developer-id"
        if signing_profile == "developer-id" and not all((
            args.public_key, args.team_id, args.build_id, args.build_date
        )):
            parser.error("stamp and package require --public-key, --team-id, --build-id and --build-date")
        if signing_profile == "ad-hoc" and not all((args.public_key, args.build_id, args.build_date)):
            parser.error("ad-hoc stamp and package require --public-key, --build-id and --build-date")
        if signing_profile == "ad-hoc" and (args.output is not None) != (args.mode == "package"):
            parser.error("ad-hoc packaging requires --output; ad-hoc stamping does not accept it")
        signing_configuration(args.public_key, args.team_id, signing_profile)
    repo = SCRIPTS.parent
    head = run("git", "-C", repo, "rev-parse", "HEAD")
    public_main = head if args.local_candidate else run("git", "-C", repo, "rev-parse", "refs/remotes/origin/main")
    require(head == public_main == args.source_commit and not run("git", "-C", repo, "status", "--porcelain"),
            "use the clean, reviewed public main commit")
    require(args.local_candidate or run("git", "-C", repo, "remote", "get-url", "origin") in {
        "https://github.com/elevatesoft/Fleck.git", "https://github.com/elevatesoft/fleck.git",
        "git@github.com:elevatesoft/Fleck.git", "git@github.com:elevatesoft/fleck.git",
    }, "origin must be the canonical public repository")
    tree = run("git", "-C", repo, "rev-parse", "HEAD^{tree}")
    version, _ = IDENTITY["product_version"](repo)
    notes_version = candidate_base_version(version) if args.local_candidate else version
    notes = (repo / "docs/release-notes" / (notes_version + ".md")).read_text(encoding="utf-8")
    summary = {**release_summary(notes_version, notes), "version": version}
    name = f"Fleck {version} Build {args.build_number}"
    app = args.app
    require(app.is_dir() and not app.is_symlink() and app.name == name + ".app",
            "use a fresh, versioned stage app")
    if args.mode != "stamp-notes":
        expected = stable_stamp(version, head, tree, args.build_number, args.build_id,
                                args.build_date, args.public_key, args.team_id, signing_profile,
                                analytics_token=os.environ.get("FLECK_POSTHOG_PROJECT_TOKEN"),
                                candidate=args.local_candidate)
    if args.mode in ("stamp", "stamp-notes"):
        plist = app / "Contents/Info.plist"
        require(not plist.is_symlink() and not (app / "Contents").is_symlink()
                and not (app / "Contents/_CodeSignature").exists(),
                "stamp only an unsigned staged app")
        info = plistlib.loads(plist.read_bytes())
        validate_public_plist(info, edition=args.edition)
        if args.mode == "stamp-notes":
            require("SUFeedURL" not in info and "SUPublicEDKey" not in info
                    and info.get("CFBundleShortVersionString") == version
                    and info.get("FleckVersion") == version
                    and info.get("CFBundleVersion") == IDENTITY["bundle_version"](args.build_number)
                    and info.get("FleckBuildFlavor") in (None, "public-stable"),
                    "notes-only requires a matching public stage without updater configuration")
            write_summary(app, summary)
            return
        require(not any(key in info for key in ("SUFeedURL", "SUPublicEDKey", "FleckBuildFlavor",
                                               "FleckDevelopmentAccess")),
                "refusing to restamp a development, private, or preconfigured app")
        require(all(type(info.get(k)) is type(v) and info[k] == v for k, v in POLICY.items()),
                "staged app does not use the required Sparkle defaults")
        write_summary(app, summary)
        plist.write_bytes(plistlib.dumps({**info, **expected}))
    else:
        require(args.output is not None, "--output is required for packaging")
        result = package(app, args.output, expected, args.team_id, name, summary, signing_profile,
                         args.edition)
        if args.local_candidate:
            result["localCandidate"] = True
        print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"error: {error}") from None
