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
import shlex
import shutil
import subprocess
import sys
import tempfile
import zipfile


SCRIPTS = Path(__file__).resolve().parent
ROOT = SCRIPTS.parent
IDENTITY = runpy.run_path(str(SCRIPTS / "fleck-build-identity.py"))
STABLE = runpy.run_path(str(SCRIPTS / "fleck-stable-update-package.py"))
REPOSITORY = "elevatesoft/Fleck"
VERSION = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
FILING_SOURCE = ROOT / "Assets/FilingModelSource"
BUNDLE_ID = "com.harryjin.fleck"
SPARKLE_LINK = "@rpath/Sparkle.framework/Versions/B/Sparkle"
SPARKLE_LICENSE_SHA256 = "389a4e4e9a32f059775b13a06e25a591445ba229d2838d26dd3e7c0c45127cfe"
AVFOUNDATION = "/System/Library/Frameworks/AVFoundation.framework/Versions/A/AVFoundation"
SDK_REEXPORTS = {
    "/System/Library/PrivateFrameworks/AVFCapture.framework/Versions/A/AVFCapture": AVFOUNDATION,
    "/System/Library/PrivateFrameworks/AVFCore.framework/Versions/A/AVFCore": AVFOUNDATION,
    "/System/Library/PrivateFrameworks/UIFoundation.framework/Versions/A/UIFoundation":
        "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
}
CHECKS = {
    "macOS ordinary graph and package",
    "macOS ordinary repeat and bundle validation",
    "macOS Enhanced Local candidate gates",
    "macOS build and tests",
}
LIBRARIES = {
    "swift-sdk": (("MCP",), {
        "LICENSE": "0382b0057770ca05e9c350a50aa3b1c1fea84da0bc81d723bf00b9aa841be58a",
    }),
    "eventsource": (("EventSource",), {
        "LICENSE.md": "2f9b695627d569a3ce452b2c03fdd34310df78c8ea94edfafd9ce38381e5b502",
    }),
    "swift-system": (("SystemPackage", "CSystem"), {
        "LICENSE.txt": "2245a990b635558be210fb3eb4f8a6f7a49aebc0fefbf5859146a65ddc7ddcf3",
    }),
    "swift-log": (("Logging",), {
        "LICENSE.txt": "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
        "NOTICE.txt": "879b241d49b407215a0ad8e1c6a71c358d7b29591b090cf379d37a5f50cff918",
    }),
    "swift-nio": ((
        "CNIOAtomics", "CNIODarwin", "CNIOFreeBSD", "CNIOLinux", "CNIOOpenBSD", "CNIOWASI",
        "CNIOWindows", "NIOConcurrencyHelpers", "NIOCore", "_NIOBase64", "_NIODataStructures",
    ), {
        "LICENSE.txt": "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
        "NOTICE.txt": "d25ed2452b3476c342082d11e4e8bf5459174d2836124f842b499850bcebc50e",
    }),
    "swift-atomics": (("Atomics", "_AtomicsShims"), {
        "LICENSE.txt": "770af8291f708538d8ff885a0bbc4e045cd700531741c4f99528d435c14d7f55",
    }),
    "swift-collections": (("ContainersPreview", "DequeModule", "InternalCollectionsUtilities"), {
        "LICENSE.txt": "770af8291f708538d8ff885a0bbc4e045cd700531741c4f99528d435c14d7f55",
    }),
}
FIRST_PARTY_MODULES = {
    "Fleck", "FleckApp", "FleckCore", "FleckAgentProtocol", "FleckAgentBridge",
    "fleck-agent", "CFleckEventHTTP", "FleckFiling", "FleckCleanup", "FleckNext",
}
# FleckFiling is the local package Packages/FleckFiling, with no dependencies of its own
FILING_OBJECTS = frozenset(name + ".swift.o" for name in (
    "CoreMLFilingModel", "FilingEngine", "FilingGate", "FilingJudge", "FilingJudgeWeights", "FilingModel", "NoteFiler",
    "OpeningCommand", "PieceSplitter", "SecondTopicCheck", "Text", "TokenizerTables", "WordPieceTokenizer",
))
# FleckCleanup is the local package Packages/FleckCleanup, with no dependencies of its own
CLEANUP_OBJECTS = frozenset(name + ".swift.o" for name in (
    "Alignment", "Checker", "CleanupEngine", "CleanupPrompt", "Corrections", "HelperJob",
    "HelperProcess", "Pattern", "Polish", "Repair", "Values", "Words",
))
FLECK_NEXT_OBJECTS = frozenset(name + ".swift.o" for name in (
    "PDFPageLayout", "RGBHex", "WebLinkDestination",
))
EDITIONS = {"apple-speech": True, "full": False}
ENHANCED_MODULES = (
    "FleckEnhancedCandidateDependencies", "FluidAudio", "FastClusterWrapper", "MachTaskSelfWrapper",
)
FLUIDAUDIO_REVISION = "19600a485baa4998812e4654b70d2bab8f2c9949"
FLUIDAUDIO_NOTICES = {
    "fluidaudio-19600a4-LICENSE": (
        "LICENSE", "c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4"),
    "fluidaudio-fastcluster-LICENSE.md": (
        "ThirdPartyLicenses/fastcluster-LICENSE.md",
        "67594dbe4a7477719c8160373e7767c2c319ef966a6042f76846a18af02cde0a"),
    "fluidaudio-vbx-LICENSE.md": (
        "ThirdPartyLicenses/vbx-LICENSE.md",
        "08e57fdb5187c816e937916f1e176aadb400ca76f4b3b493d69730ec8f10dd80"),
}
FILING_LICENSES = (
    "docs/licenses/models/filing/LICENSE-Apache-2.0.txt",
    "docs/licenses/models/filing/LICENSE-MIT-microsoft-unilm.txt",
    "docs/licenses/models/filing/sentence-transformers-NOTICE.txt",
    "docs/licenses/models/CC-BY-4.0-legalcode.txt",
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(*args, env=None):
    return subprocess.check_output(args, text=True, env=env, cwd=ROOT,
                                   stderr=subprocess.STDOUT).strip()


def run_verified(*args, env=None):
    try:
        return run(*args, env=env)
    except subprocess.CalledProcessError as error:
        raise ValueError((error.output or "").strip() or str(error)) from None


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


def manual_plist(base, identity, edition="apple-speech"):
    require(edition in EDITIONS, "unknown release edition")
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
        "FleckAppleDictationOnly": EDITIONS[edition],
        "FleckDevelopmentAccess": False,
    })
    return info


def sparkle_stage_plist(base, edition="apple-speech"):
    require(edition in EDITIONS, "unknown release edition")
    info = {**base, "FleckAppleDictationOnly": EDITIONS[edition]}
    STABLE["validate_public_plist"](info, edition=edition)
    require(not any(key.startswith("Fleck") or key in ("SUFeedURL", "SUPublicEDKey") for key in base),
            "the unsigned Sparkle stage must not include any build or updater configuration")
    require(all(type(info.get(key)) is type(value) and info[key] == value
                for key, value in STABLE["POLICY"].items()),
            "the Sparkle stage must preserve all signed-update policy defaults")
    return info


def verify_executables(app, sdk, sparkle=False):
    contents = app / "Contents"
    helper = "SharedSupport/fleck-cleanup-helper"
    for path in ("MacOS/Fleck", "SharedSupport/fleck-agent", *((helper,) if (contents / helper).is_file() else ())):
        binary = contents / path
        require(run("xcrun", "lipo", "-archs", binary) == "arm64", "expected arm64-only executables")
        load_commands = run("xcrun", "vtool", "-show-build", binary)
        require(re.search(r"platform\s+MACOS\b[\s\S]*?minos\s+14\.0\b", load_commands),
                "unexpected deployment target")
        check_dynamic_links(run("xcrun", "otool", "-L", binary), run("xcrun", "otool", "-l", binary), sdk,
                            sparkle=sparkle and path == "MacOS/Fleck")


def verify_bundle(app, info, files, sdk, edition="apple-speech"):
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
    verify_executables(app, sdk)
    for item in (app, contents / "SharedSupport/fleck-agent"):
        require("Signature=adhoc" in run("/usr/bin/codesign", "--display", "--verbose=4", item).splitlines(),
                "expected the explicitly approved ad-hoc signature")
    run_verified(SCRIPTS / "check-release-size.sh", *STABLE["release_size_arguments"](edition), app)


def runtime_search_paths(load_commands):
    rpaths = re.findall(r"^\s*cmd LC_RPATH\s*\n\s*cmdsize \d+\s*\n\s*path (.+) \(offset \d+\)$",
                        load_commands, re.MULTILINE)
    require(len(rpaths) == len(re.findall(r"^\s*cmd LC_RPATH\s*$", load_commands, re.MULTILINE)),
            "unrecognized LC_RPATH entry")
    return rpaths


def dynamic_library_paths(listing):
    lines = listing.splitlines()
    require(len(lines) > 1 and lines[0].endswith(":"), "missing dynamic library listing")
    for row in lines[1:]:
        match = re.fullmatch(r"\s*(.+) \(compatibility version [^,]+, current version [^,)]+(?:, weak)?\)", row)
        require(match is not None, "unrecognized dynamic library entry")
        yield match[1]


def check_dynamic_links(listing, load_commands, sdk, sparkle=False):
    rpaths = runtime_search_paths(load_commands)
    require(all(path == "/usr/lib/swift" for path in rpaths), "non-system runtime search path")
    if sparkle:
        STABLE["validate_sparkle_linkage"](listing)
    for path in dynamic_library_paths(listing):
        if sparkle and path == STABLE["SPARKLE_INSTALL_NAME"]:
            continue
        if "/usr/lib/swift" in rpaths and re.fullmatch(r"@rpath/libswift\w*\.dylib", path):
            path = path.replace("@rpath/", "/usr/lib/swift/", 1)
        system = path.startswith(("/usr/lib/", "/System/Library/Frameworks/")) and ".." not in path.split("/")
        require(system, f"non-system dynamic library: {path}")
        stub = sdk / path.lstrip("/")
        stub = stub.with_suffix(".tbd") if stub.suffix == ".dylib" else stub.with_name(stub.name + ".tbd")
        require(stub.is_file() and stub.resolve().is_relative_to(sdk), f"library is not in the macOS SDK: {path}")


def verify_sdk_reexports(binary, sdk, private_names):
    loads = set(dynamic_library_paths(run("xcrun", "otool", "-L", binary)))
    for private_name in sorted(private_names):
        public_name = SDK_REEXPORTS[private_name]
        require(private_name not in loads, f"direct private framework load: {private_name}")
        public_stub = sdk / (public_name.lstrip("/") + ".tbd")
        missing = f"missing public SDK re-export of {private_name} from loaded {public_name}"
        require(public_name in loads and public_stub.is_file() and public_stub.resolve() == public_stub, missing)
        header = public_stub.read_text().partition("\n---")[0]
        install_name = re.search(r"^install-name:[ \t]*(.+)$", header, re.MULTILINE)
        section = re.search(r"^reexported-libraries:[ \t]*\n((?:[ \t][^\n]*\n?)+)", header, re.MULTILINE)
        groups = re.findall(
            r"^[ \t]+-[ \t]+targets:[ \t]*\[([^\]]+)\][ \t]*\n[ \t]+libraries:[ \t]*\[([^\]]+)\]",
            section[1], re.MULTILINE,
        ) if section else []
        require(install_name and install_name[1].strip().strip("'\"") == public_name
                and any({"arm64-macos", "arm64e-macos"} & {target.strip() for target in targets.split(",")}
                        and private_name in {item.strip().strip("'\"") for item in libraries.split(",")}
                        for targets, libraries in groups), missing)


def check_link_maps(maps, build_dir, sdk, toolchain, names, sparkle_link=None):
    required = set(names)
    allowed = FIRST_PARTY_MODULES | required
    linked = set()
    sparkle_count = 0
    sdk_reexports = {sdk / (name.lstrip("/") + ".tbd"): name for name in SDK_REEXPORTS}
    require(maps, "missing release link maps")
    for link_map in maps:
        text = link_map.read_text()
        require("# Arch: arm64" in text.splitlines(), "unexpected release map architecture")
        _, marker, remainder = text.partition("# Object files:\n")
        objects, end, _ = remainder.partition("# Sections:")
        require(marker and end, "unrecognized release link map format")
        indices = set()
        private_names = set()
        for row in objects.strip("\n").splitlines():
            match = re.fullmatch(r"\[\s*(\d+)\]\s+(.+)", row)
            require(match and match[1] not in indices, "unrecognized release link map entry")
            indices.add(match[1])
            item = match[2]
            if match[1] == "0" and item == "linker synthesized":
                continue
            require(item.startswith("/"), f"unclassified link input: {item}")
            path = Path(re.sub(r"(?<=\.a)\([^/]+\)$", "", item)).resolve()
            if sparkle_link == (link_map, path):
                sparkle_count += 1
                continue
            if path.is_relative_to(build_dir):
                parts = path.relative_to(build_dir).parts
                require(len(parts) > 1 and parts[0].endswith(".build")
                        and parts[0][:-6] in allowed and path.suffix == ".o"
                        and (parts[0] != "FleckFiling.build" or path.name in FILING_OBJECTS)
                        and (parts[0] != "FleckCleanup.build" or path.name in CLEANUP_OBJECTS)
                        and (parts[0] != "FleckNext.build" or path.name in FLECK_NEXT_OBJECTS),
                        f"unaudited module or object in release link map: {item}")
                linked.add(parts[0][:-6])
                continue
            sdk_stub = path.suffix == ".tbd" and any(path.is_relative_to(sdk / folder)
                for folder in ("usr/lib", "System/Library/Frameworks"))
            if sdk_stub:
                continue
            if (path in sdk_reexports and path.is_file() and Path(item).name == path.name
                    and Path(item).parent.resolve() == path.parent):
                private_names.add(sdk_reexports[path])
                continue
            swift_toolchain = path.is_relative_to(toolchain / "usr/lib/swift/macosx") and re.fullmatch(
                r"libswift(?:Compatibility\w*\.a|\w*\.tbd)", path.name)
            clang_runtime = path.is_relative_to(toolchain / "usr/lib/clang") and re.fullmatch(
                r"libclang_rt\.osx\.a", path.name)
            require(swift_toolchain or clang_runtime, f"unclassified link input: {item}")
        require(len(indices) > 1, "release map is missing linked objects")
        if private_names:
            verify_sdk_reexports(build_dir / link_map.stem, sdk, private_names)
    require(required <= linked, "missing expected third-party modules in release link maps")
    require(sparkle_link is None or sparkle_count == 1, "expected exactly one pinned Sparkle link input")


def sparkle_build_inputs(scratch, bin_dir, pins):
    checkout = scratch / "checkouts/Sparkle"
    require(run("git", "-C", checkout, "rev-parse", "HEAD") == pins.get("sparkle")
            and not run("git", "-C", checkout, "status", "--porcelain"),
            "Sparkle checkout is not at the locked revision")
    artifact = scratch / "artifacts/sparkle/Sparkle"
    framework = artifact / "Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
    binary_path = "Versions/B/Sparkle"
    info_path = "Versions/B/Resources/Info.plist"
    binary = (framework / binary_path).resolve(strict=True)
    require(binary.is_relative_to(scratch.resolve(strict=True)), "Sparkle artifact escaped its build directory")
    info_bytes = (framework / info_path).read_bytes()
    info = plistlib.loads(info_bytes)
    require(info.get("CFBundleShortVersionString") == "2.10.0", "unexpected Sparkle framework version")
    license_file = ROOT / "docs/licenses/Sparkle-2.10.0-LICENSE.txt"
    require(digest(artifact / "LICENSE") == digest(license_file) == SPARKLE_LICENSE_SHA256,
            "Sparkle artifact license does not match the preserved upstream license")
    linked_framework = bin_dir / "Sparkle.framework"
    linked_binary = (linked_framework / binary_path).resolve(strict=True)
    require(linked_binary.is_relative_to(bin_dir) and digest(linked_binary) == digest(binary)
            and (linked_framework / info_path).read_bytes() == info_bytes,
            "SwiftPM's linked Sparkle framework does not match the pinned artifact")
    return framework, linked_binary, license_file


def verify_library_notices(scratch, pins, edition="apple-speech"):
    files = {}
    for package, (_, notices) in LIBRARIES.items():
        checkout = scratch / "checkouts" / package
        require(package in pins and run("git", "-C", checkout, "rev-parse", "HEAD") == pins[package]
                and not run("git", "-C", checkout, "status", "--porcelain"),
                f"{package} checkout is not at the locked revision")
        for notice, sha in notices.items():
            file = checkout / notice
            require(digest(file) == sha, f"{package} {notice} does not match the pinned notice")
            files[f"{package}-{notice}"] = file
    if edition == "full":
        candidate_pins = {pin["identity"]: pin["state"]["revision"]
                          for pin in json.loads((ROOT / "Packages/FleckEnhancedCandidateDependencies/Package.resolved")
                                                .read_text())["pins"]}
        require(candidate_pins.get("fluidaudio") == FLUIDAUDIO_REVISION,
                "the enhanced candidate lockfile does not pin the reviewed FluidAudio revision")
        checkout = scratch / "checkouts/FluidAudio"
        require(run("git", "-C", checkout, "rev-parse", "HEAD") == FLUIDAUDIO_REVISION
                and not run("git", "-C", checkout, "status", "--porcelain"),
                "FluidAudio checkout is not at the locked revision")
        for name, (relative, sha) in FLUIDAUDIO_NOTICES.items():
            file = checkout / relative
            require(digest(file) == sha, f"FluidAudio {relative} does not match the pinned notice")
            files[name] = file
    return files


def set_stage_linkage(app, toolchain):
    executable = app / "Contents/MacOS/Fleck"
    run("xcrun", "install_name_tool", "-change", SPARKLE_LINK, STABLE["SPARKLE_INSTALL_NAME"], executable)
    prefix = re.escape(str(toolchain / "usr/lib"))
    for binary in (executable, app / "Contents/SharedSupport/fleck-agent"):
        for path in runtime_search_paths(run("xcrun", "otool", "-l", binary)):
            if re.fullmatch(prefix + r"/swift(?:-[0-9]+(?:\.[0-9]+)*)?/macosx", path):
                run("xcrun", "install_name_tool", "-delete_rpath", path, binary)


def archive(app, archive_path, info, files, sdk, edition="apple-speech"):
    run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", app, archive_path)
    with zipfile.ZipFile(archive_path) as zipped:
        names = zipped.namelist()
        require(names and zipped.testzip() is None and len(set(names)) == len(names)
                and all(name.startswith(app.name + "/") and "\\" not in name
                        and ".." not in name.split("/") for name in names),
                "ZIP must contain only the versioned app and pass CRC validation")
    with tempfile.TemporaryDirectory(dir=archive_path.parent) as extraction:
        run("/usr/bin/ditto", "-x", "-k", archive_path, extraction)
        verify_bundle(Path(extraction) / app.name, info, files, sdk, edition)


def remove_build_search_paths(helper):
    """The helper links only system libraries, so the search paths its build left are removed."""
    extra = [path for path in runtime_search_paths(run("xcrun", "otool", "-l", helper)) if path != "/usr/lib/swift"]
    for path in extra:
        require(path == "@loader_path" or re.fullmatch(r"/Applications/[^/]+\.app/.+/usr/lib/swift[-.0-9]*/macosx", path),
                f"unexpected search path in the cleanup helper: {path}")
        run("xcrun", "install_name_tool", "-delete_rpath", path, helper)
    if extra:
        run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", "com.harryjin.fleck.cleanup-helper", helper)


def copy_cleanup_engine(engine, contents):
    """The helper, its Metal library and our adapter; the base model is downloaded by the app."""
    require(engine is not None, "this source cleans up dictation; supply --cleanup-engine")
    engine = engine.resolve(strict=True)
    run_verified(SCRIPTS / "verify-cleanup-engine.sh", engine)
    helper = contents / "SharedSupport/fleck-cleanup-helper"
    shutil.copyfile(engine / "fleck-cleanup-helper", helper)
    helper.chmod(0o755)
    remove_build_search_paths(helper)
    shutil.copytree(engine / "mlx-swift_Cmlx.bundle", contents / "SharedSupport/mlx-swift_Cmlx.bundle",
                    copy_function=shutil.copyfile)
    source = contents / "Resources/CleanupModelSource"
    shutil.copytree(engine / "adapter", source / "adapter", copy_function=shutil.copyfile)
    shutil.copyfile(SCRIPTS / "cleanup-model-recipe.json", source / "recipe.json")


def copy_cleanup_notices(resources):
    """License texts for the libraries linked into the cleanup helper, and the model's notice."""
    native = ROOT / "docs/licenses/native"
    sums = {name: sha for sha, name in (line.split() for line in (native / "SHA256SUMS").read_text().splitlines())}
    rows = [line.split("\t") for line in (native / "SOURCES.tsv").read_text().splitlines()[1:]]
    names = [row[2] for row in rows
             if row[1] == "Swift Collections" or row[0] == "enhanced" and not row[2].startswith("fluidaudio-")]
    require(len(names) > 15, "the cleanup helper's license list is incomplete")
    for name in names:
        require(digest(native / name) == sums[name], f"{name} does not match its pinned text")
        shutil.copyfile(native / name, resources / "Licenses" / name)
    shutil.copyfile(ROOT / "docs/licenses/models/cleanup-model-NOTICE.txt",
                    resources / "Licenses/cleanup-model-NOTICE.txt")


def copy_vocabulary_joint(joint, resources):
    """Parakeet's joint network as Fleck changed it, for the Vocabulary audio check (CC BY 4.0)."""
    require(joint is not None, "this source checks Vocabulary against audio; supply --vocabulary-joint")
    joint = joint.resolve(strict=True)
    run_verified(SCRIPTS / "verify-vocabulary-joint.sh", joint)
    shutil.copytree(joint, resources / "VocabularyJoint", copy_function=shutil.copyfile)
    run_verified(SCRIPTS / "verify-vocabulary-joint.sh", resources / "VocabularyJoint")


def split_symbols(binaries, symbols):
    """Keeps a dSYM for each binary, then drops the debug map that names build folders."""
    symbols.mkdir()
    for binary in binaries:
        dsym = symbols / (binary.name + ".dSYM")
        log = run("xcrun", "dsymutil", binary, "-o", dsym)
        require("unable to open object file" not in log, f"incomplete debug symbols for {binary.name}")
        uuids = [re.findall(r"UUID: ([0-9A-F-]{36})", run("xcrun", "dwarfdump", "--uuid", item))
                 for item in (binary, dsym)]
        require(uuids[0] and uuids[0] == uuids[1], f"debug symbols do not match {binary.name}")
        run("xcrun", "strip", "-S", binary)


def build(args, output, scratch):
    edition = args.edition
    require(platform.system() == "Darwin" and platform.machine() == "arm64", "requires Apple silicon macOS")
    if edition == "apple-speech":
        require("FLECK_ENHANCED_CANDIDATE" not in os.environ, "unset the Enhanced graph flag")
    else:
        require("FLECK_APPLE_DICTATION_ONLY" not in os.environ, "unset the Apple Speech-only flag")
    require(not args.stage_sparkle or os.environ.get("FLECK_BUILD_WITHOUT_SPARKLE") != "1",
            "unset FLECK_BUILD_WITHOUT_SPARKLE for a Sparkle stage")
    local = getattr(args, "local_candidate", False)
    if local:
        require(args.stage_sparkle and re.fullmatch(r"\d+\.\d+\.\d+-beta\.[1-9]\d*", VERSION),
                "a local candidate is a Sparkle stage with an X.Y.Z-beta.N VERSION")
    else:
        require("-" not in VERSION and IDENTITY["product_version"](ROOT) == (VERSION, VERSION),
                "the manual release applies only to an unsuffixed stable VERSION")
    check_main = (lambda _: None) if local else verify_main
    if edition == "full":
        require(FILING_SOURCE.is_dir() and not FILING_SOURCE.is_symlink(), "missing the filing model source")
    commit, tree = IDENTITY["source_state"](ROOT)
    require(commit == args.source_commit, "requested source does not match the clean checkout")
    check_main(commit)
    if not local:
        route = f"repos/{REPOSITORY}/actions/runs/{args.ci_run}"
        run_info = json.loads(run("gh", "api", route))
        jobs = json.loads(run("gh", "api", route + "/jobs?per_page=100"))["jobs"]
        verify_ci(commit, run_info, jobs)

    build_env = {"FLECK_APPLE_DICTATION_ONLY": "1"} if edition == "apple-speech" else {"FLECK_ENHANCED_CANDIDATE": "1"}
    env = dict(os.environ, **build_env,
               FLECK_BUILD_WITHOUT_SPARKLE="0" if args.stage_sparkle else "1")
    sdk = run("xcrun", "--sdk", "macosx", "--show-sdk-version")
    sdk_path = Path(run("xcrun", "--sdk", "macosx", "--show-sdk-path")).resolve(strict=True)
    toolchain = Path(run("xcrun", "--find", "swiftc")).resolve(strict=True).parents[2]
    products = "Fleck", "fleck-agent"
    maps = [scratch / (product + ".map") for product in products]
    backend = ("--build-system", "native") if args.stage_sparkle or edition == "full" else ()
    build_scratch = scratch / "build" if edition == "full" else scratch
    scratch_root = scratch
    if local and os.environ.get("FLECK_CANDIDATE_SCRATCH"):
        # a candidate may keep its build folder, so an interrupted build resumes
        scratch_root = build_scratch = Path(os.environ["FLECK_CANDIDATE_SCRATCH"]).resolve()
        build_scratch.mkdir(parents=True, exist_ok=True)
        # an up-to-date product is not relinked, so its link map has to outlive the run
        maps = [build_scratch / (product + ".map") for product in products]
    args_base = ("swift", "build", "-c", "release", "--arch", "arm64",
                 "--scratch-path", str(build_scratch), *backend,
                 "--disable-automatic-resolution", "--disable-local-rpath",
                 # public dependencies need no login, and a keychain prompt would stall the build
                 "--disable-keychain")
    commands = []
    for product, link_map in zip(products, maps):
        header_pad = ("-Xlinker", "-headerpad_max_install_names") if args.stage_sparkle and product == "Fleck" else ()
        commands.append((*args_base, "--product", product, "-Xlinker", "-map", "-Xlinker", str(link_map),
                         "-Xlinker", "-platform_version", "-Xlinker", "macos",
                         "-Xlinker", "14.0", "-Xlinker", sdk, *header_pad))
    show_bin_path = (*args_base, "--show-bin-path")
    if edition == "full":
        marker = scratch / "bin-path"
        script = scratch / "build-full-edition.sh"
        script.write_text(
            "#!/bin/sh\nset -eu\n"
            + "".join(" ".join(shlex.quote(part) for part in command) + "\n" for command in commands)
            + " ".join(shlex.quote(part) for part in show_bin_path)
            + " > " + shlex.quote(str(marker)) + "\n")
        script.chmod(0o700)
        run_verified(SCRIPTS / "resolve-enhanced-candidate.sh", str(build_scratch), str(script),
                     env={**env, "FLECK_DISABLE_KEYCHAIN": "1"})
        bin_dir = Path(marker.read_text().strip()).resolve(strict=True)
    else:
        for command in commands:
            subprocess.run(command, cwd=ROOT, env=env, check=True)
        bin_dir = Path(subprocess.check_output(
            show_bin_path, cwd=ROOT, env=env, text=True
        ).strip()).resolve(strict=True)
    require(bin_dir.is_relative_to(scratch_root.resolve(strict=True)), "release build escaped its scratch directory")
    pins = {pin["identity"]: pin["state"]["revision"]
            for pin in json.loads((ROOT / "Package.resolved").read_text())["pins"]}
    sparkle_inputs = sparkle_build_inputs(build_scratch, bin_dir, pins) if args.stage_sparkle else None
    required_modules = [module for modules, _ in LIBRARIES.values() for module in modules]
    if edition == "full":
        required_modules += list(ENHANCED_MODULES)
    check_link_maps(maps, bin_dir, sdk_path, toolchain, required_modules,
                    sparkle_link=(maps[0], sparkle_inputs[1]) if sparkle_inputs else None)
    library_notices = verify_library_notices(build_scratch, pins, edition)

    IDENTITY["source_state"](ROOT, {"sourceCommit": commit, "sourceTree": tree})
    check_main(commit)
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
    split_symbols((contents / "MacOS/Fleck", contents / "SharedSupport/fleck-agent"), directory / "dSYM")
    for asset in ("fleck-mark.png", "FleckAppIcon.icns", "FleckAppIconDark.icns"):
        shutil.copy2(ROOT / "Assets" / asset, resources / asset)
    for file in (ROOT / "LICENSE", ROOT / "NOTICE", ROOT / "THIRD_PARTY_NOTICES.md",
                 ROOT / "docs/licenses/Lucide-0.511.0-LICENSE.txt",
                 ROOT / "docs/licenses/Feather-4.29.2-LICENSE.txt"):
        shutil.copy2(file, resources / "Licenses" / file.name)
    for name, file in library_notices.items():
        shutil.copy2(file, resources / "Licenses" / name)
    if edition == "full":
        bundle = bin_dir / "Fleck_FleckApp.bundle"
        require(bundle.is_dir() and not bundle.is_symlink(), "missing the full-edition resource bundle")
        shutil.copytree(bundle, resources / "Fleck_FleckApp.bundle")
        require((resources / "Fleck_FleckApp.bundle/EnhancedModelManifest.json").is_file(),
                "the full-edition resource bundle is missing its model manifest")
        source = resources / "FilingModelSource"
        shutil.copytree(FILING_SOURCE, source)
        shutil.copy2(SCRIPTS / "filing-model-recipe.json", source / "recipe.json")
        run_verified(SCRIPTS / "verify-filing-models.sh", "--app-source", source)
        if (SCRIPTS / "verify-cleanup-engine.sh").is_file():
            copy_cleanup_engine(args.cleanup_engine, contents)
            copy_cleanup_notices(resources)
        if (SCRIPTS / "verify-vocabulary-joint.sh").is_file():
            copy_vocabulary_joint(args.vocabulary_joint, resources)
        for file in (ROOT / "Sources/FleckApp/Resources/ThirdPartyNotices.md",
                     *(ROOT / relative for relative in FILING_LICENSES)):
            shutil.copy2(file, resources / "Licenses" / file.name)
    run(sys.executable, SCRIPTS / "generate-changelog-resource.py", "--check")
    changelog = ROOT / "Sources/FleckApp/Resources"
    shutil.copy2(changelog / "FleckChangelog.json", resources / "FleckChangelog.json")
    (resources / "FleckChangelogMedia").mkdir()
    for image in sorted((changelog / "FleckChangelogMedia").glob("*.jpg")):
        shutil.copy2(image, resources / "FleckChangelogMedia" / image.name)

    base_info = plistlib.loads((ROOT / "Sources/FleckApp/Info.plist").read_bytes())
    if sparkle_inputs:
        framework, _, license_file = sparkle_inputs
        frameworks = contents / "Frameworks"
        frameworks.mkdir()
        run("/usr/bin/ditto", framework, frameworks / framework.name)
        shutil.copy2(license_file, resources / "Licenses" / license_file.name)
        set_stage_linkage(app, toolchain)
        (contents / "Info.plist").write_bytes(plistlib.dumps(sparkle_stage_plist(base_info, edition)))
        verify_executables(app, sdk_path, sparkle=True)
        STABLE["ad_hoc_bundle_manifest"](app)
        run_verified(SCRIPTS / "check-release-size.sh", *STABLE["release_size_arguments"](edition), app)
        IDENTITY["source_state"](ROOT, identity)
        check_main(commit)
        with (directory / "sparkle-stage-receipt.json").open("x") as stream:
            json.dump({**identity, "ciRun": args.ci_run, "app": app.name, "stageStatus": "unsealed",
                       **({"localCandidate": True} if local else {})}, stream, indent=2)
            stream.write("\n")
        return app

    info = manual_plist(base_info, identity, edition)
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    run(sys.executable, SCRIPTS / "fleck-stable-update-package.py", "stamp-notes",
        "--app", app, "--source-commit", commit, "--build-number", str(identity["buildNumber"]),
        *STABLE["release_size_arguments"](edition))
    run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", BUNDLE_ID + ".agent",
        contents / "SharedSupport/fleck-agent")
    if (app / STABLE["CLEANUP_HELPER"]).is_file():
        run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", BUNDLE_ID + ".cleanup-helper",
            app / STABLE["CLEANUP_HELPER"])
    run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", BUNDLE_ID, app)
    files = {p.relative_to(contents): digest(p) for p in contents.rglob("*")
             if p.is_file() and "_CodeSignature" not in p.parts}
    verify_bundle(app, info, files, sdk_path, edition)
    with tempfile.TemporaryDirectory(dir=directory) as stage:
        candidate = Path(stage) / (name + "-arm64.zip")
        archive(app, candidate, info, files, sdk_path, edition)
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
    parser = argparse.ArgumentParser(
        description=f"Build the manual {VERSION} package or an unsealed Sparkle stage from green public main.",
        allow_abbrev=False)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--ci-run", type=int, default=0)
    parser.add_argument("--local-candidate", action="store_true",
                        help="unpublishable rehearsal from a clean local commit with a beta VERSION")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--stage-sparkle", action="store_true",
                        help="build only an unsealed Sparkle-enabled app and its stage receipt")
    parser.add_argument("--edition", choices=tuple(EDITIONS), default="apple-speech",
                        help="release edition to build (default: apple-speech)")
    parser.add_argument("--cleanup-engine", type=Path,
                        help="the pinned cleanup engine directory, for a source that cleans up dictation")
    parser.add_argument("--vocabulary-joint", type=Path,
                        help="the pinned joint network directory, for a source with the Vocabulary audio check")
    args = parser.parse_args()
    try:
        require(re.fullmatch(r"[0-9a-f]{40}", args.source_commit)
                and (args.ci_run == 0 if args.local_candidate else args.ci_run > 0),
                "supply the exact source commit, and a CI run unless building a local candidate")
        output = args.output.resolve(strict=True)
        require(output.is_dir() and not args.output.is_symlink() and not output.is_relative_to(ROOT),
                "supply a real release output directory outside the checkout")
        # SwiftPM compiles the build folder's path into the app, so it must not name a user
        with tempfile.TemporaryDirectory(prefix="fleck-release-build-", dir="/private/tmp") as stage:
            print(build(args, output, Path(stage)))
    except (OSError, ValueError, subprocess.CalledProcessError, IDENTITY["IdentityError"]) as error:
        parser.exit(1, f"error: {error}\n")


if __name__ == "__main__":
    main()
