#!/usr/bin/env python3
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import zipfile


SCRIPTS = Path(__file__).resolve().parent
ROOT = SCRIPTS.parent
IDENTITY = runpy.run_path(str(SCRIPTS / "fleck-build-identity.py"))
REPOSITORY = "elevatesoft/Fleck"
VERSION = "1.13.0"
BUNDLE_ID = "com.harryjin.fleck"
CHECKS = {
    "macOS ordinary graph and package",
    "macOS ordinary repeat and bundle validation",
    "macOS Enhanced Local candidate gates",
    "macOS build and tests",
}
LIBRARIES = {
    "swift-sdk": ("MCP", {
        "LICENSE": "0382b0057770ca05e9c350a50aa3b1c1fea84da0bc81d723bf00b9aa841be58a",
    }),
    "eventsource": ("EventSource", {
        "LICENSE.md": "2f9b695627d569a3ce452b2c03fdd34310df78c8ea94edfafd9ce38381e5b502",
    }),
    "swift-system": ("SystemPackage", {
        "LICENSE.txt": "2245a990b635558be210fb3eb4f8a6f7a49aebc0fefbf5859146a65ddc7ddcf3",
    }),
    "swift-log": ("Logging", {
        "LICENSE.txt": "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
        "NOTICE.txt": "879b241d49b407215a0ad8e1c6a71c358d7b29591b090cf379d37a5f50cff918",
    }),
}
FIRST_PARTY_MODULES = {
    "Fleck", "FleckApp", "FleckCore", "FleckAgentProtocol", "FleckAgentBridge",
    "fleck-agent", "CFleckEventHTTP",
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(*args, env=None):
    return subprocess.check_output(args, text=True, env=env, cwd=ROOT,
                                   stderr=subprocess.STDOUT).strip()


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def verify_ci(commit, run_info, jobs):
    require(run_info["repository"]["id"] == 1310071245 and not run_info["repository"]["private"],
            "CI must belong to the canonical public repository")
    require(run_info["head_sha"] == commit and run_info["head_branch"] == "main"
            and run_info["workflow_id"] == 319343840
            and run_info["status"] == "completed" and run_info["conclusion"] == "success",
            "the exact public main commit must have a green CI run")
    require(CHECKS <= {job["name"] for job in jobs
                      if job["status"] == "completed" and job["conclusion"] == "success"},
            "all three macOS lanes and their aggregate must pass on exact main")


def verify_main(commit):
    ref = json.loads(run("gh", "api", f"repos/{REPOSITORY}/git/ref/heads/main"))
    require(ref["object"]["sha"] == commit, "release source is not the current public main")


def manual_plist(base, identity):
    require(base.get("CFBundleIdentifier") == BUNDLE_ID and base.get("CFBundleExecutable") == "Fleck",
            "unexpected application identity")
    require(not any(key in base for key in ("SUFeedURL", "SUPublicEDKey", "NSAppTransportSecurity")),
            "manual release must use default transport security and no updater configuration")
    info = {key: value for key, value in base.items() if not key.startswith(("Fleck", "SU"))}
    number = identity["buildNumber"]
    info.update({
        "CFBundleShortVersionString": VERSION,
        "CFBundleVersion": IDENTITY["bundle_version"](number),
        "FleckVersion": VERSION,
        "FleckBuildNumber": str(number),
        "FleckBuildID": identity["buildID"],
        "FleckBuildDate": identity["buildDate"],
        "FleckSourceCommit": identity["sourceCommit"],
        "FleckSourceTree": identity["sourceTree"],
        "FleckBuildFlavor": "public-stable",
        "FleckBuildConfiguration": "Release",
        "FleckCandidateStatus": "Public stable release",
        "FleckAppleDictationOnly": True,
        "FleckDevelopmentAccess": False,
    })
    return info


def verify_bundle(app, info, files, sdk):
    contents = app / "Contents"
    require(plistlib.loads((contents / "Info.plist").read_bytes()) == info,
            "application metadata does not match the manual release identity")
    require(not (contents / "Frameworks").exists(), "manual release must not embed Sparkle")
    require({p.relative_to(contents) for p in contents.rglob("*") if p.is_file()
             and "_CodeSignature" not in p.parts} == set(files), "unexpected bundle contents")
    require(all(not p.is_symlink() for p in contents.rglob("*")), "unexpected bundle symlink")
    require(all(digest(contents / p) == value for p, value in files.items()),
            "bundle files do not match the signed originals")
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
    for p in ("MacOS/Fleck", "SharedSupport/fleck-agent"):
        binary = contents / p
        require(run("xcrun", "lipo", "-archs", binary) == "arm64", "expected arm64-only executables")
        load_commands = run("xcrun", "vtool", "-show-build", binary)
        require(re.search(r"platform\s+MACOS\b[\s\S]*?minos\s+14\.0\b", load_commands),
                "unexpected deployment target")
        check_dynamic_links(run("xcrun", "otool", "-L", binary), run("xcrun", "otool", "-l", binary), sdk)
    for item in (app, contents / "SharedSupport/fleck-agent"):
        require("Signature=adhoc" in run("/usr/bin/codesign", "--display", "--verbose=4", item).splitlines(),
                "expected the explicitly approved ad-hoc signature")
    run(SCRIPTS / "check-release-size.sh", app)


def check_dynamic_links(listing, load_commands, sdk):
    rpaths = re.findall(r"^\s*cmd LC_RPATH\s*\n\s*cmdsize \d+\s*\n\s*path (.+) \(offset \d+\)$",
                        load_commands, re.MULTILINE)
    require(len(rpaths) == len(re.findall(r"^\s*cmd LC_RPATH\s*$", load_commands, re.MULTILINE)),
            "unrecognized LC_RPATH entry")
    require(all(path == "/usr/lib/swift" for path in rpaths), "non-system runtime search path")
    lines = listing.splitlines()
    require(len(lines) > 1 and lines[0].endswith(":"), "missing dynamic library listing")
    for row in lines[1:]:
        match = re.fullmatch(r"\s*(.+) \(compatibility version [^,]+, current version [^,)]+(?:, weak)?\)", row)
        require(match is not None, "unrecognized dynamic library entry")
        path = match[1]
        if "/usr/lib/swift" in rpaths and re.fullmatch(r"@rpath/libswift\w*\.dylib", path):
            path = path.replace("@rpath/", "/usr/lib/swift/", 1)
        system = path.startswith(("/usr/lib/", "/System/Library/Frameworks/")) and ".." not in path.split("/")
        require(system, f"non-system dynamic library: {path}")
        stub = sdk / path.lstrip("/")
        stub = stub.with_suffix(".tbd") if stub.suffix == ".dylib" else stub.with_name(stub.name + ".tbd")
        require(stub.is_file() and stub.resolve().is_relative_to(sdk), f"library is not in the macOS SDK: {path}")


def check_link_maps(maps, build_dir, sdk, toolchain, names):
    required = set(names)
    allowed = FIRST_PARTY_MODULES | required | {"CSystem"}
    linked = set()
    require(maps, "missing release link maps")
    for link_map in maps:
        text = link_map.read_text()
        require("# Arch: arm64" in text.splitlines(), "unexpected release map architecture")
        _, marker, remainder = text.partition("# Object files:\n")
        objects, end, _ = remainder.partition("# Sections:")
        require(marker and end, "unrecognized release link map format")
        indices = set()
        for row in objects.strip("\n").splitlines():
            match = re.fullmatch(r"\[\s*(\d+)\]\s+(.+)", row)
            require(match and match[1] not in indices, "unrecognized release link map entry")
            indices.add(match[1])
            item = match[2]
            if match[1] == "0" and item == "linker synthesized":
                continue
            require(item.startswith("/"), f"unclassified link input: {item}")
            path = Path(re.sub(r"(?<=\.a)\([^/]+\)$", "", item)).resolve()
            if path.is_relative_to(build_dir):
                parts = path.relative_to(build_dir).parts
                require(len(parts) > 1 and parts[0].endswith(".build")
                        and parts[0][:-6] in allowed and path.suffix == ".o",
                        f"unaudited module or object in release link map: {item}")
                linked.add(parts[0][:-6])
                continue
            sdk_stub = path.suffix == ".tbd" and any(path.is_relative_to(sdk / folder)
                for folder in ("usr/lib", "System/Library/Frameworks"))
            swift_toolchain = path.is_relative_to(toolchain / "usr/lib/swift/macosx") and re.fullmatch(
                r"libswift(?:Compatibility\w*\.a|\w*\.tbd)", path.name)
            clang_runtime = path.is_relative_to(toolchain / "usr/lib/clang") and re.fullmatch(
                r"libclang_rt\.osx\.a", path.name)
            require(sdk_stub or swift_toolchain or clang_runtime, f"unclassified link input: {item}")
        require(len(indices) > 1, "release map is missing linked objects")
    require(required <= linked, "missing expected third-party modules in release link maps")


def archive(app, archive_path, info, files, sdk):
    run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", app, archive_path)
    with zipfile.ZipFile(archive_path) as zipped:
        names = zipped.namelist()
        require(names and zipped.testzip() is None and len(set(names)) == len(names)
                and all(name.startswith(app.name + "/") and "\\" not in name
                        and ".." not in name.split("/") for name in names),
                "ZIP must contain only the versioned app and pass CRC validation")
    with tempfile.TemporaryDirectory(dir=archive_path.parent) as extraction:
        run("/usr/bin/ditto", "-x", "-k", archive_path, extraction)
        verify_bundle(Path(extraction) / app.name, info, files, sdk)


def build(args, output, scratch):
    require(platform.system() == "Darwin" and platform.machine() == "arm64", "requires Apple silicon macOS")
    require("FLECK_ENHANCED_CANDIDATE" not in os.environ, "unset the Enhanced graph flag")
    require(IDENTITY["product_version"](ROOT) == (VERSION, VERSION),
            "the manual release exception applies only to the approved stable VERSION")
    commit, tree = IDENTITY["source_state"](ROOT)
    require(commit == args.source_commit, "requested source does not match the clean checkout")
    verify_main(commit)
    route = f"repos/{REPOSITORY}/actions/runs/{args.ci_run}"
    run_info = json.loads(run("gh", "api", route))
    jobs = json.loads(run("gh", "api", route + "/jobs?per_page=100"))["jobs"]
    verify_ci(commit, run_info, jobs)

    env = dict(os.environ, FLECK_APPLE_DICTATION_ONLY="1", FLECK_BUILD_WITHOUT_SPARKLE="1")
    sdk = run("xcrun", "--sdk", "macosx", "--show-sdk-version")
    sdk_path = Path(run("xcrun", "--sdk", "macosx", "--show-sdk-path")).resolve(strict=True)
    toolchain = Path(run("xcrun", "--find", "swiftc")).resolve(strict=True).parents[2]
    products = "Fleck", "fleck-agent"
    maps = [scratch / (product + ".map") for product in products]
    args_base = ("swift", "build", "-c", "release", "--arch", "arm64",
                 "--scratch-path", scratch, "--disable-automatic-resolution", "--disable-local-rpath")
    for product, link_map in zip(products, maps):
        subprocess.run((*args_base, "--product", product, "-Xlinker", "-map", "-Xlinker", link_map,
                        "-Xlinker", "-platform_version", "-Xlinker", "macos",
                        "-Xlinker", "14.0", "-Xlinker", sdk), cwd=ROOT, env=env, check=True)
    bin_dir = Path(run(*args_base, "--show-bin-path", env=env)).resolve(strict=True)
    require(bin_dir.is_relative_to(scratch.resolve(strict=True)), "release build escaped its scratch directory")
    check_link_maps(maps, bin_dir, sdk_path, toolchain, (module for module, _ in LIBRARIES.values()))

    IDENTITY["source_state"](ROOT, {"sourceCommit": commit, "sourceTree": tree})
    verify_main(commit)
    database = IDENTITY["DEFAULT_DATABASE"]
    require(database.is_file() and not database.is_symlink(), "canonical build allocator is unavailable")
    identity = {
        "sourceCommit": commit, "sourceTree": tree, "productVersion": VERSION,
        "flavor": "public-stable", "configuration": "Release",
        "buildDate": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }
    identity["buildNumber"], identity["buildID"] = IDENTITY["allocate"](database, identity)
    name = f'Fleck {VERSION} Build {identity["buildNumber"]}'
    directory = output / name
    directory.mkdir(mode=0o700)
    app = directory / (name + ".app")
    contents = app / "Contents"
    resources = contents / "Resources"
    for folder in ("MacOS", "SharedSupport", "Resources/Licenses"):
        (contents / folder).mkdir(parents=True)
    shutil.copy2(bin_dir / "Fleck", contents / "MacOS/Fleck")
    shutil.copy2(bin_dir / "fleck-agent", contents / "SharedSupport/fleck-agent")
    for asset in ("fleck-mark.png", "FleckAppIcon.icns", "FleckAppIconDark.icns"):
        shutil.copy2(ROOT / "Assets" / asset, resources / asset)
    for file in (ROOT / "LICENSE", ROOT / "NOTICE", ROOT / "THIRD_PARTY_NOTICES.md",
                 ROOT / "docs/licenses/Lucide-0.511.0-LICENSE.txt",
                 ROOT / "docs/licenses/Feather-4.29.2-LICENSE.txt"):
        shutil.copy2(file, resources / "Licenses" / file.name)
    pins = {pin["identity"]: pin["state"]["revision"]
            for pin in json.loads((ROOT / "Package.resolved").read_text())["pins"]}
    for package, (_, notices) in LIBRARIES.items():
        checkout = scratch / "checkouts" / package
        require(run("git", "-C", checkout, "rev-parse", "HEAD") == pins[package]
                and not run("git", "-C", checkout, "status", "--porcelain"),
                f"{package} checkout is not at the locked revision")
        for notice, sha in notices.items():
            file = checkout / notice
            require(digest(file) == sha, f"{package} {notice} does not match the pinned notice")
            shutil.copy2(file, resources / "Licenses" / (package + "-" + notice))

    info = manual_plist(plistlib.loads((ROOT / "Sources/FleckApp/Info.plist").read_bytes()), identity)
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    run(sys.executable, SCRIPTS / "fleck-stable-update-package.py", "stamp-notes",
        "--app", app, "--source-commit", commit, "--build-number", str(identity["buildNumber"]))
    run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", BUNDLE_ID + ".agent",
        contents / "SharedSupport/fleck-agent")
    run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", BUNDLE_ID, app)
    files = {p.relative_to(contents): digest(p) for p in contents.rglob("*")
             if p.is_file() and "_CodeSignature" not in p.parts}
    verify_bundle(app, info, files, sdk_path)
    with tempfile.TemporaryDirectory(dir=directory) as stage:
        candidate = Path(stage) / (name + "-arm64.zip")
        archive(app, candidate, info, files, sdk_path)
        IDENTITY["source_state"](ROOT, identity)
        verify_main(commit)
        checksum = digest(candidate)
        final = directory / candidate.name
        os.link(candidate, final)
    receipt = {
        **identity, "ciRun": args.ci_run, "zip": final.name, "zipSHA256": checksum,
        "executableSHA256": files[Path("MacOS/Fleck")], "architecture": "arm64",
        "signature": "ad-hoc", "notarized": False, "inAppInstall": False,
    }
    with (directory / "release-receipt.json").open("x") as stream:
        json.dump(receipt, stream, indent=2)
        stream.write("\n")
    with (directory / "SHA256SUMS.txt").open("x") as stream:
        stream.write(f'{checksum}  {final.name.replace(" ", ".")}\n')
    return final


def main():
    parser = argparse.ArgumentParser(description="Build the approved manual 1.13.0 GitHub release from green public main.")
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--ci-run", type=int, required=True)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    try:
        require(re.fullmatch(r"[0-9a-f]{40}", args.source_commit) and args.ci_run > 0,
                "supply the exact public source commit and numeric CI run")
        output = args.output.resolve(strict=True)
        require(output.is_dir() and not args.output.is_symlink() and not output.is_relative_to(ROOT),
                "supply a real release output directory outside the checkout")
        with tempfile.TemporaryDirectory(prefix=".fleck-manual-stage-", dir=output) as stage:
            print(build(args, output, Path(stage)))
    except (OSError, ValueError, subprocess.CalledProcessError, IDENTITY["IdentityError"]) as error:
        parser.exit(1, f"error: {error}\n")


if __name__ == "__main__":
    main()
