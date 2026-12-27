#!/usr/bin/env python3
"""Validate and stage the private Build 469 NativeRuntime reuse input."""

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import stat
import subprocess
import sys
import zipfile


DONOR_NAME = "Fleck 1.15.0-beta.39 Build 469"
DONOR_COMMIT = "80c3152be0bde84fe15e92774c33b1d2cdedfa38"
DONOR_TREE = "ea34f877eebfa28bde290f6f0f2a93e0d2fed3df"
DONOR_ID = "71e596bf-6283-4576-9e95-f872f8036ab7"
ZIP_SHA256 = "3842c01be85e76a82efaafc0150589d10e4521a234ed40f2ddb930e9141bc046"
ZIP_SIZE = 46196447
RUNTIME_PATH = Path("Tools/GemmaCleanupBenchmark/NativeRuntime")
RUNTIME_TREE = "aa9f8b064bdc9988b385400aa4eae0923574f051"
LOCK_SHA256 = "28f08df988d6314aa2c9e4fc1aca3864a81fcccf91e07f78c62e95ff82e71962"
MLX_REVISIONS = {
    "mlx-swift": "0bb916c67f4b9e5c682cbe02a42c701c93ab5021",
    "mlx-swift-lm": "bd4b7434e6bdb588c7ef55706ff8904cb7fd4c57",
}
PACKAGER = Path("Scripts/build-parakeet-test-app.sh")
CHECKER = Path("Scripts/fleck-prebuilt-native-runtime.py")
HELPER = Path("gemma-cleanup-helper")
HELPER_IDENTIFIER = "com.harryjin.fleck.gemma-cleanup-helper"
CMLX = Path("mlx-swift_Cmlx.bundle")
PAYLOADS = {
    HELPER: "aa34482c3b67d692ba9cbe813c0d1db74930bb7c7153ad2e3d9719e9a94860e6",
    CMLX / "Contents/Info.plist": "b005f285457e34088bde3ef84072b8df1197f2364e5a5c22e48ce3708815beac",
    CMLX / "Contents/Resources/default.metallib": "0214ad23cc2fa1df961eb7e2118881bd4b2bdb0183546ef537fff1a2a61e2ada",
}
RECEIPT_KEY = "FleckPrebuiltNativeRuntime"
RECEIPT = {
    "mode": "prebuilt-native-runtime",
    "donorBuildID": DONOR_ID,
    "donorBuildNumber": 469,
    "donorSourceCommit": DONOR_COMMIT,
    "donorSourceTree": DONOR_TREE,
    "donorZipSHA256": ZIP_SHA256,
    "nativeRuntimeTree": RUNTIME_TREE,
    "packageResolvedSHA256": LOCK_SHA256,
    "mlxRevisions": MLX_REVISIONS,
    "buildProfile": "GemmaCleanupNativeRuntime / Release / generic macOS / arm64 / lock-only",
    "payloadSHA256": {str(path): digest for path, digest in PAYLOADS.items()},
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def require_type(path, kind):
    require(stat.S_IFMT(path.lstat().st_mode) == kind, f"unexpected type: {path}")


def require_canonical(path):
    require(path.is_absolute() and path.resolve(strict=True) == path,
            f"path must be absolute, canonical, and free of symlinks: {path}")


def directories_for(files):
    return {parent for file in files for parent in file.parents}


def verify_layout(root, files):
    directories = directories_for(files)
    for directory in sorted(directories):
        require_type(root / directory, stat.S_IFDIR)
        expected = {path.name for path in set(files) | directories
                    if path != directory and path.parent == directory}
        require({entry.name for entry in (root / directory).iterdir()} == expected,
                f"unexpected directory contents: {root / directory}")
    for relative in files:
        require_type(root / relative, stat.S_IFREG)


def tool(*args):
    return subprocess.check_output(args, stderr=subprocess.PIPE,
                                   env={**os.environ, "GIT_NO_REPLACE_OBJECTS": "1"})


def build_profile(script):
    lines = [line.strip() for line in script.decode("utf-8").splitlines()]
    start = lines.index('cd -- "$gemma_cleanup_package"')
    end = lines.index("build", start)
    profile = lines[start:end + 1]
    for prefix in ("readonly gemma_cleanup_package=", "readonly deployment_target=", "readonly xcodebuild_path=",
                   "readonly gemma_derived_data=", "readonly gemma_products_root=",
                   "readonly portable_swift_runtime_name="):
        profile.extend(line for line in lines if line.startswith(prefix))
    return profile


def verify_source(repo):
    def git(*args):
        return tool("/usr/bin/git", "-C", repo, *args)

    for ref, expected in (
        (f"{DONOR_COMMIT}^{{tree}}", DONOR_TREE),
        (f"{DONOR_COMMIT}:{RUNTIME_PATH}", RUNTIME_TREE),
        (f"HEAD:{RUNTIME_PATH}", RUNTIME_TREE),
    ):
        require(git("rev-parse", "--verify", ref).decode().strip() == expected,
                f"source tree does not match the pinned NativeRuntime input: {ref}")
    root = repo / RUNTIME_PATH
    require_canonical(root)
    blobs = {}
    for entry in git("ls-tree", "-rz", RUNTIME_TREE).split(b"\0")[:-1]:
        metadata, name = entry.decode().split("\t", 1)
        mode, kind, oid = metadata.split()
        require((mode, kind) == ("100644", "blob"), "unexpected NativeRuntime Git entry type")
        blobs[Path(name)] = oid
    verify_layout(root, blobs)
    for relative, oid in blobs.items():
        path = root / relative
        require(not path.stat().st_mode & 0o111 and path.read_bytes() == git("cat-file", "blob", oid),
                f"NativeRuntime checkout differs from its pinned tree: {relative}")
    lock = (root / "Package.resolved").read_bytes()
    require(hashlib.sha256(lock).hexdigest() == LOCK_SHA256,
            "NativeRuntime lockfile differs from the pinned transitive dependency lock")
    pins = {pin["identity"]: pin["state"]["revision"] for pin in json.loads(lock)["pins"]}
    require(all(pins.get(name) == revision for name, revision in MLX_REVISIONS.items()),
            "NativeRuntime MLX revisions differ from the pinned transitive dependency lock")
    for script in (PACKAGER, CHECKER):
        require_type(repo / script, stat.S_IFREG)
        require((repo / script).read_bytes() == git("show", f"HEAD:{script}"),
                f"packaging script is not committed: {script}")
    packager = (repo / PACKAGER).read_bytes()
    require(build_profile(packager) == build_profile(git("show", f"{DONOR_COMMIT}:{PACKAGER}")),
            "NativeRuntime build flags/profile differ from Build 469")


def read_donor(path):
    require_canonical(path)
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as file:
        info = os.fstat(file.fileno())
        require(stat.S_ISREG(info.st_mode) and info.st_size == ZIP_SIZE,
                "donor must be the pinned Build 469 ZIP")
        snapshot = file.read(ZIP_SIZE + 1)
    require(hashlib.sha256(snapshot).hexdigest() == ZIP_SHA256,
            "donor ZIP SHA-256 does not match the Build 469 receipt")
    with zipfile.ZipFile(io.BytesIO(snapshot)) as archive:
        entries = archive.infolist()

        def member(name, kind):
            matches = [entry for entry in entries if entry.filename == name]
            require(len(matches) == 1 and stat.S_IFMT(matches[0].external_attr >> 16) == kind,
                    f"missing, duplicate, or unsafe donor ZIP entry: {name}")
            return matches[0]

        app = f"{DONOR_NAME}.app/"
        support = f"{app}Contents/SharedSupport/"
        for directory in (app, f"{app}Contents/", support):
            member(directory, stat.S_IFDIR)
        identity = plistlib.loads(archive.read(member(f"{app}Contents/Info.plist", stat.S_IFREG)))
        for key, expected in {
            "CFBundleIdentifier": "com.harryjin.fleck",
            "FleckBuildFlavor": "parakeet",
            "FleckBuildConfiguration": "Debug",
            "FleckBuildNumber": "469",
            "FleckBuildLabel": DONOR_NAME,
            "FleckVersion": "1.15.0-beta.39",
            "FleckBuildID": DONOR_ID,
            "FleckSourceCommit": DONOR_COMMIT,
            "FleckSourceTree": DONOR_TREE,
        }.items():
            require(identity.get(key) == expected, f"donor identity mismatch: {key}")
        dirs = directories_for(PAYLOADS) - {Path(".")}
        cmlx_dirs = {f"{support}{directory}/" for directory in dirs}
        cmlx_files = {f"{support}{file}" for file in PAYLOADS if CMLX in file.parents}
        cmlx_prefix = f"{support}{CMLX}"
        require({entry.filename for entry in entries
                 if entry.filename == cmlx_prefix or entry.filename.startswith(f"{cmlx_prefix}/")}
                == cmlx_dirs | cmlx_files, "unexpected donor Cmlx bundle contents")
        for name in cmlx_dirs:
            member(name, stat.S_IFDIR)
        payloads = {}
        for path, digest in PAYLOADS.items():
            data = archive.read(member(f"{support}{path}", stat.S_IFREG))
            require(hashlib.sha256(data).hexdigest() == digest, f"donor byte mismatch: {path}")
            payloads[path] = data
    return payloads


def verify_payloads(support):
    require_canonical(support)
    verify_layout(support / CMLX, {path.relative_to(CMLX) for path in PAYLOADS if CMLX in path.parents})
    for path, digest in PAYLOADS.items():
        file = support / path
        require_type(file, stat.S_IFREG)
        require(hashlib.sha256(file.read_bytes()).hexdigest() == digest, f"staged byte mismatch: {path}")
    helper = support / HELPER
    require(os.access(helper, os.X_OK), "staged NativeRuntime helper is not executable")
    require(tool("/usr/bin/lipo", "-archs", helper).strip() == b"arm64",
            "staged NativeRuntime helper is not arm64-only")
    tool("/usr/bin/codesign", "--verify", "--strict", helper)
    details = subprocess.check_output(
        ["/usr/bin/codesign", "-dv", "--verbose=4", helper], stderr=subprocess.STDOUT
    ).splitlines()
    require(b"Signature=adhoc" in details and f"Identifier={HELPER_IDENTIFIER}".encode() in details,
            "staged NativeRuntime helper does not have the pinned ad-hoc signature identifier")


def stage_payloads(destination, payloads):
    require_canonical(destination)
    require_type(destination, stat.S_IFDIR)
    (destination / CMLX / "Contents/Resources").mkdir(parents=True)
    for relative, data in payloads.items():
        path = destination / relative
        with path.open("xb") as file:
            file.write(data)
        path.chmod(0o755 if relative == HELPER else 0o644)
    verify_payloads(destination)


def app_receipt(app, stamp=False):
    info_path = app / "Contents/Info.plist"
    require_canonical(info_path)
    require_type(info_path, stat.S_IFREG)
    verify_payloads(app / "Contents/SharedSupport")
    with info_path.open("rb") as file:
        info = plistlib.load(file)
    if stamp:
        require(RECEIPT_KEY not in info, "staged app already contains NativeRuntime provenance")
        with info_path.open("wb") as file:
            info[RECEIPT_KEY] = RECEIPT
            plistlib.dump(info, file)
    else:
        require(info.get(RECEIPT_KEY) == RECEIPT, "staged app NativeRuntime provenance does not match")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    donor = commands.add_parser("donor")
    donor.add_argument("--repo", type=Path, required=True)
    donor.add_argument("--zip", type=Path, required=True)
    donor.add_argument("--stage-to", type=Path)
    stamp = commands.add_parser("stamp")
    stamp.add_argument("--repo", type=Path, required=True)
    stamp.add_argument("app", type=Path)
    verify = commands.add_parser("verify")
    verify.add_argument("app", type=Path)
    verify.add_argument("--receipt-text", action="store_true")
    args = parser.parse_args()
    try:
        if args.command == "donor":
            verify_source(args.repo)
            payloads = read_donor(args.zip)
            if args.stage_to is not None:
                stage_payloads(args.stage_to, payloads)
        elif args.command == "stamp":
            verify_source(args.repo)
            app_receipt(args.app, stamp=True)
        else:
            app_receipt(args.app)
            if args.receipt_text:
                print(f"NativeRuntime provenance: {json.dumps(RECEIPT, sort_keys=True)}")
    except (OSError, ValueError, subprocess.CalledProcessError, zipfile.BadZipFile,
            plistlib.InvalidFileException) as error:
        sys.exit(f"error: prebuilt NativeRuntime: {error}")


if __name__ == "__main__":
    main()
