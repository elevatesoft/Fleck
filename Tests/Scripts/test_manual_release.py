import copy
from pathlib import Path
import plistlib
import runpy
import shutil
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/fleck-manual-release.py"
MANUAL = runpy.run_path(str(SCRIPT))


class ManualReleaseTests(unittest.TestCase):
    def setUp(self):
        self.commit = "a" * 40
        self.ci_run = {
            "repository": {"id": 1310071245, "private": False},
            "head_sha": self.commit, "head_branch": "main", "workflow_id": 319343840,
            "status": "completed", "conclusion": "success",
        }
        self.jobs = [
            {"name": name, "status": "completed", "conclusion": "success"}
            for name in MANUAL["CHECKS"]
        ]
        self.identity = {
            "buildNumber": 358,
            "buildID": "30c5dff0-22a4-401a-9702-fb0690b1f51b",
            "buildDate": "2026-11-30T19:00:00Z",
            "sourceCommit": self.commit, "sourceTree": "b" * 40,
        }
        self.plist = {
            "CFBundleIdentifier": "com.harryjin.fleck",
            "CFBundleExecutable": "Fleck",
            "SUEnableAutomaticChecks": False,
        }

    def test_exact_main_requires_each_mac_lane_and_aggregate(self):
        MANUAL["verify_ci"](self.commit, self.ci_run, self.jobs)
        for job in range(len(self.jobs)):
            without_check = copy.deepcopy(self.jobs)
            without_check[job]["conclusion"] = "skipped"
            with self.assertRaisesRegex(ValueError, "three macOS lanes"):
                MANUAL["verify_ci"](self.commit, self.ci_run, without_check)

    def test_foreign_or_other_head_ci_is_rejected(self):
        for changes in (
            {"head_sha": "b" * 40},
            {"head_branch": "release"},
            {"repository": {"id": 123, "private": False}},
            {"repository": {"id": 1310071245, "private": True}},
            {"workflow_id": 1},
        ):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                MANUAL["verify_ci"](self.commit, {**self.ci_run, **changes}, self.jobs)

    def test_release_guard_matches_the_approved_stable_source_version(self):
        checkout_version = (MANUAL["ROOT"] / "VERSION").read_text(encoding="utf-8").strip()
        self.assertEqual(MANUAL["VERSION"], checkout_version)
        product_version = MANUAL["IDENTITY"]["product_version"]
        self.assertEqual(product_version(MANUAL["ROOT"]), (checkout_version, checkout_version.split("-", 1)[0]))
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for value, stable in (("2.0.0", "2.0.0"), ("2.0.0-beta.1", "2.0.0")):
                with self.subTest(value=value):
                    (root / "VERSION").write_text(value + "\n", encoding="utf-8")
                    self.assertEqual(product_version(root), (value, stable))

    def test_manual_plist_disables_updater_and_development_without_losing_identity(self):
        plist = MANUAL["manual_plist"](self.plist, self.identity)
        self.assertIs(plist["FleckAppleDictationOnly"], True)
        self.assertIs(plist["FleckDevelopmentAccess"], False)
        self.assertEqual(plist["CFBundleShortVersionString"], MANUAL["VERSION"])
        self.assertEqual(plist["CFBundleVersion"], "1.3.57")
        self.assertEqual(plist["FleckSourceCommit"], self.commit)
        self.assertFalse(any(key.startswith("SU") for key in plist))
        for key in ("SUFeedURL", "SUPublicEDKey", "NSAppTransportSecurity"):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "no updater configuration"):
                MANUAL["manual_plist"]({**self.plist, key: "fixture"}, self.identity)

    def test_sparkle_stage_plist_keeps_policy_without_configuring_an_updater(self):
        base = MANUAL["STABLE"]["POLICY"] | self.plist
        info = MANUAL["sparkle_stage_plist"](base)
        self.assertEqual(info, base | {"FleckAppleDictationOnly": True})
        for key, value in (
            ("SUFeedURL", "https://example.invalid"), ("SUPublicEDKey", ""),
            ("FleckBuildFlavor", "developer"), ("FleckDevelopmentAccess", False),
            ("SURequireSignedFeed", False), ("SUSignedFeedFailureExpirationInterval", False),
            ("NSAppTransportSecurity", {}),
        ):
            with self.subTest(key=key), self.assertRaises(ValueError):
                MANUAL["sparkle_stage_plist"](base | {key: value})

    def test_link_map_requires_audited_library_set(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            build, sdk, toolchain = (root / leaf for leaf in ("build", "sdk", "toolchain"))
            link_map = root / "helper.map"
            entries = [
                "linker synthesized", build / "MCP.build/MCP.o", build / "FleckAgentBridge.build/Main.o",
                sdk / "usr/lib/libSystem.tbd",
                str(toolchain / "usr/lib/swift/macosx/libswiftCompatibility56.a") + "(CompatibilityOverride.o)",
            ]

            def write_map(objects, destination=link_map):
                rows = "".join(f"[{i:3d}] {item}\n" for i, item in enumerate(objects))
                destination.write_text("# Arch: arm64\n# Object files:\n" + rows + "# Sections:\n")

            write_map(entries)
            MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, ("MCP",))
            write_map(entries + [build / "FleckNext.build/WebLinkDestination.swift.o"])
            MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, ("MCP",))
            write_map(entries + [build / "FleckNext.build/Unreviewed.swift.o"])
            with self.assertRaisesRegex(ValueError, "unaudited module or object"):
                MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, ("MCP",))
            write_map(entries)
            with self.assertRaisesRegex(ValueError, "missing expected"):
                MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, ("MCP", "EventSource"))
            write_map(entries + [build / "UnexpectedLibrary.build/Code.o"])
            with self.assertRaisesRegex(ValueError, "unaudited module"):
                MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, ("MCP",))

            for unknown in (
                root / "injected/MCP.build/Code.o",
                root / "loose.o",
                str(root / "libUnreviewed.a") + "(Code.o)",
                sdk / "System/Library/PrivateFrameworks/Private.tbd",
            ):
                with self.subTest(unknown=unknown):
                    write_map(entries + [unknown])
                    with self.assertRaisesRegex(ValueError, "unclassified link input"):
                        MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, ("MCP",))

            sparkle = build / "Sparkle.framework/Versions/B/Sparkle"
            helper_map = root / "second.map"
            write_map(entries, helper_map)
            args = ([link_map, helper_map], build, sdk, toolchain, ("MCP",))
            with self.assertRaisesRegex(ValueError, "exactly one pinned Sparkle"):
                write_map(entries)
                MANUAL["check_link_maps"](*args, sparkle_link=(link_map, sparkle))
            write_map(entries + [sparkle])
            MANUAL["check_link_maps"](*args, sparkle_link=(link_map, sparkle))
            with self.assertRaisesRegex(ValueError, "unaudited module"):
                MANUAL["check_link_maps"](*args)
            write_map(entries + [sparkle], helper_map)
            with self.assertRaisesRegex(ValueError, "unaudited module"):
                MANUAL["check_link_maps"](*args, sparkle_link=(link_map, sparkle))

    def test_private_sdk_stub_requires_a_public_reexport_and_no_direct_load(self):
        public = "/System/Library/Frameworks/AVFoundation.framework/Versions/A/AVFoundation"
        private = "/System/Library/PrivateFrameworks/AVFCapture.framework/Versions/A/AVFCapture"
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            build, sdk, toolchain = (root / leaf for leaf in ("build", "sdk", "toolchain"))
            framework, capture = (sdk / (name[1:] + ".tbd") for name in (public, private))
            for stub in (framework, capture):
                stub.parent.mkdir(parents=True)
                stub.touch()
            alias = root / capture.name
            alias.symlink_to(capture)
            public_stub = (
                "--- !tapi-tbd\ntbd-version: 4\n"
                f"install-name: '{public}'\n"
                "reexported-libraries:\n"
                "  - targets: [ arm64e-macos ]\n"
                "    libraries: [ '/usr/lib/libSystem.B.dylib',\n"
                f"                 '{private}' ]\n"
                f"--- !tapi-tbd\ninstall-name: '{private}'\n"
            )
            link_map = root / "Fleck.map"
            inputs = (build / "FleckApp.build/Main.o", framework, capture)

            def write_map(objects):
                rows = "".join(f"[{i:3d}] {item}\n" for i, item in enumerate(objects, 1))
                link_map.write_text("# Arch: arm64\n# Object files:\n[  0] linker synthesized\n"
                                    + rows + "# Sections:\n")

            def listing(*names):
                return "Fleck:\n" + "".join(
                    f"\t{name} (compatibility version 1.0.0, current version 1.0.0)\n"
                    for name in names
                )

            def audit():
                MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, ())

            shipped_loads = listing(public)

            def run(*args):
                self.assertEqual(args, ("xcrun", "otool", "-L", build / "Fleck"))
                return shipped_loads

            framework.write_text(public_stub)
            write_map(inputs)
            with patch.dict(MANUAL["check_link_maps"].__globals__, {"run": run}):
                audit()
                shipped_loads = listing(public, private)
                with self.assertRaisesRegex(ValueError, "direct private framework load"):
                    audit()
                shipped_loads = listing("/usr/lib/libSystem.B.dylib")
                with self.assertRaisesRegex(ValueError, "public SDK re-export"):
                    audit()
                shipped_loads = listing(public)
                for stub in (
                    public_stub.replace(f"'{private}' ]", f"'{private}Extra' ]"),
                    public_stub.replace("reexported-libraries:", "unrelated-field:"),
                    public_stub.replace(f"install-name: '{public}'", "install-name: '/fake/AVFoundation'"),
                    public_stub.replace("arm64e-macos", "arm64e-maccatalyst"),
                ):
                    framework.write_text(stub)
                    with self.assertRaisesRegex(ValueError, "public SDK re-export"):
                        audit()
                framework.write_text(public_stub)
                write_map((inputs[0], capture))
                audit()
                for bad_path in (alias, root / "intruder" / capture.name):
                    write_map((*inputs[:2], bad_path))
                    with self.assertRaisesRegex(ValueError, "unclassified link input"):
                        audit()

    def test_release_map_can_list_multiple_reexports_without_listing_the_public_parent(self):
        av = "/System/Library/Frameworks/AVFoundation.framework/Versions/A/AVFoundation"
        appkit = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
        private = "/System/Library/PrivateFrameworks/"
        origins = {
            av: (private + "AVFCapture.framework/Versions/A/AVFCapture",
                 private + "AVFCore.framework/Versions/A/AVFCore"),
            appkit: (private + "UIFoundation.framework/Versions/A/UIFoundation",),
        }
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            build, sdk, toolchain = (root / leaf for leaf in ("build", "sdk", "toolchain"))
            map_path = root / "Fleck.map"
            inputs = [build / "FleckApp.build/Main.o"]
            for parent, children in origins.items():
                stub = sdk / (parent[1:] + ".tbd")
                stub.parent.mkdir(parents=True)
                stub.write_text(f"--- !tapi-tbd\ninstall-name: '{parent}'\n"
                                "reexported-libraries:\n  - targets: [ arm64e-macos ]\n"
                                f"    libraries: [ {', '.join(map(repr, children))} ]\n")
                for child in children:
                    stub = sdk / (child[1:] + ".tbd")
                    stub.parent.mkdir(parents=True)
                    stub.touch()
                    inputs.append(stub)
            map_path.write_text("# Arch: arm64\n# Object files:\n[  0] linker synthesized\n"
                                + "".join(f"[{i:3d}] {path}\n" for i, path in enumerate(inputs, 1))
                                + "# Sections:\n")
            loads = list(origins)

            def otool(*_):
                return "Fleck:\n" + "".join(
                    f"\t{path} (compatibility version 1.0.0, current version 1.0.0)\n" for path in loads
                )

            with patch.dict(MANUAL["check_link_maps"].__globals__, {"run": otool}):
                MANUAL["check_link_maps"]([map_path], build, sdk, toolchain, ())
                for children in origins.values():
                    for child in children:
                        loads.append(child)
                        with self.subTest(child=child), self.assertRaisesRegex(ValueError, "direct private framework load"):
                            MANUAL["check_link_maps"]([map_path], build, sdk, toolchain, ())
                        loads.pop()
                loads.remove(appkit)
                with self.assertRaisesRegex(ValueError, "public SDK re-export"):
                    MANUAL["check_link_maps"]([map_path], build, sdk, toolchain, ())

    def test_linked_library_notices_must_match_the_locked_checkout_and_digest(self):
        with tempfile.TemporaryDirectory() as temp:
            scratch = Path(temp).resolve()
            checkout = scratch / "checkouts/swift-nio"
            checkout.mkdir(parents=True)
            notice = checkout / "NOTICE.txt"
            notice.write_bytes(b"pinned notice")
            metadata = {"swift-nio": (("NIOCore",), {"NOTICE.txt": MANUAL["digest"](notice)})}
            state = {("rev-parse", "HEAD"): "pinned", ("status", "--porcelain"): ""}

            def git(*args):
                self.assertEqual(args[:3], ("git", "-C", checkout))
                return state[args[3:]]

            verify = MANUAL["verify_library_notices"]
            with patch.dict(verify.__globals__, {"LIBRARIES": metadata, "run": git}):
                self.assertEqual(verify(scratch, {"swift-nio": "pinned"}), {"swift-nio-NOTICE.txt": notice})
                with self.assertRaisesRegex(ValueError, "locked revision"):
                    verify(scratch, {"swift-nio": "wrong"})
                state[("status", "--porcelain")] = " M linked-source"
                with self.assertRaisesRegex(ValueError, "locked revision"):
                    verify(scratch, {"swift-nio": "pinned"})
                state[("status", "--porcelain")] = ""
                notice.write_bytes(b"changed notice")
                with self.assertRaisesRegex(ValueError, "does not match the pinned notice"):
                    verify(scratch, {"swift-nio": "pinned"})

    def test_link_input_must_be_swiftpm_copy_of_pinned_artifact(self):
        with tempfile.TemporaryDirectory() as temp:
            scratch = Path(temp).resolve()
            build = scratch / "arm64-apple-macosx/release"
            artifact = scratch / "artifacts/sparkle/Sparkle"
            framework = artifact / "Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
            binary = Path("Versions/B/Sparkle")
            info = Path("Versions/B/Resources/Info.plist")
            (framework / info).parent.mkdir(parents=True)
            (framework / binary).write_bytes(b"locked binary")
            (framework / info).write_bytes(plistlib.dumps({"CFBundleShortVersionString": "2.10.0"}))
            shutil.copyfile(MANUAL["ROOT"] / "docs/licenses/Sparkle-2.10.0-LICENSE.txt", artifact / "LICENSE")
            linked = build / "Sparkle.framework"
            shutil.copytree(framework, linked)
            with patch.dict(MANUAL["sparkle_build_inputs"].__globals__, {
                "run": lambda *args: "pinned" if args[-2:] == ("rev-parse", "HEAD") else "",
            }):
                result = MANUAL["sparkle_build_inputs"](scratch, build, {"sparkle": "pinned"})
                self.assertEqual(result[:2], (framework, linked / binary))
                (linked / binary).write_bytes(b"other binary")
                with self.assertRaisesRegex(ValueError, "linked Sparkle framework does not match"):
                    MANUAL["sparkle_build_inputs"](scratch, build, {"sparkle": "pinned"})
                (linked / binary).write_bytes((framework / binary).read_bytes())
                (linked / info).write_bytes(b"other plist")
                with self.assertRaisesRegex(ValueError, "linked Sparkle framework does not match"):
                    MANUAL["sparkle_build_inputs"](scratch, build, {"sparkle": "pinned"})

    def test_dynamic_library_and_rpaths_must_be_system_only(self):
        def library(path):
            return f"\t{path} (compatibility version 1.0.0, current version 1.0.0)\n"

        def rpath(path):
            return f"Load command 10\n          cmd LC_RPATH\n      cmdsize 32\n         path {path} (offset 12)\n"

        with tempfile.TemporaryDirectory() as temp:
            sdk = Path(temp).resolve()
            for path in ("usr/lib/libSystem.B.tbd", "usr/lib/swift/libswift_Concurrency.tbd",
                         "System/Library/Frameworks/Speech.framework/Versions/A/Speech.tbd"):
                stub = sdk / path
                stub.parent.mkdir(parents=True, exist_ok=True)
                stub.touch()
            base = "Fleck:\n" + library("/usr/lib/libSystem.B.dylib")
            MANUAL["check_dynamic_links"](base, "", sdk)
            swift = base + library("@rpath/libswift_Concurrency.dylib")
            speech = library("/System/Library/Frameworks/Speech.framework/Versions/A/Speech")
            MANUAL["check_dynamic_links"](swift + speech.replace("1.0.0)", "1.0.0, weak)"),
                                          rpath("/usr/lib/swift"), sdk)
            for path in ("/opt/local/lib/libCustom.dylib", "@loader_path/libExtra.dylib",
                         "/usr/lib/../../tmp/libCustom.dylib", "@rpath/Sparkle.framework/Sparkle",
                         "/System/Library/PrivateFrameworks/AVFCapture.framework/Versions/A/AVFCapture"):
                with self.subTest(path=path), self.assertRaisesRegex(ValueError, "non-system dynamic library"):
                    MANUAL["check_dynamic_links"](base + library(path), rpath("/usr/lib/swift"), sdk)
            with self.assertRaisesRegex(ValueError, "not in the macOS SDK"):
                MANUAL["check_dynamic_links"](base + library("/usr/lib/libCustom.dylib"), "", sdk)
            with self.assertRaisesRegex(ValueError, "non-system runtime search path"):
                MANUAL["check_dynamic_links"](swift, rpath("/usr/lib/swift") + rpath("@loader_path"), sdk)
            sparkle = library(MANUAL["STABLE"]["SPARKLE_INSTALL_NAME"])
            MANUAL["check_dynamic_links"](base + sparkle, "", sdk, sparkle=True)
            for listing in (base, base + sparkle * 2, base + library(MANUAL["SPARKLE_LINK"])):
                with self.subTest(listing=listing), self.assertRaisesRegex(ValueError, "link Sparkle directly"):
                    MANUAL["check_dynamic_links"](listing, "", sdk, sparkle=True)
            with self.assertRaisesRegex(ValueError, "non-system dynamic library"):
                MANUAL["check_dynamic_links"](base + sparkle, "", sdk)

    def test_stage_rewrites_sparkle_and_only_strips_the_active_toolchain_runpath(self):
        app = Path("/stage/Fleck.app")
        toolchain = Path("/toolchain")
        toolchain_rpath = "/toolchain/usr/lib/swift-6.2/macosx"
        other_paths = ("/usr/lib/swift", "/other/usr/lib/swift-6.2/macosx")
        changes = []

        def run(*args):
            if args[:3] == ("xcrun", "otool", "-l"):
                return "\n".join(f"cmd LC_RPATH\ncmdsize 32\npath {path} (offset 12)"
                                 for path in (*other_paths, toolchain_rpath))
            changes.append(args[2:])

        with patch.dict(MANUAL["set_stage_linkage"].__globals__, {"run": run}):
            MANUAL["set_stage_linkage"](app, toolchain)
        self.assertEqual(changes, [
            ("-change", MANUAL["SPARKLE_LINK"], MANUAL["STABLE"]["SPARKLE_INSTALL_NAME"],
             app / "Contents/MacOS/Fleck"),
            ("-delete_rpath", toolchain_rpath, app / "Contents/MacOS/Fleck"),
            ("-delete_rpath", toolchain_rpath, app / "Contents/SharedSupport/fleck-agent"),
        ])


if __name__ == "__main__":
    unittest.main()
