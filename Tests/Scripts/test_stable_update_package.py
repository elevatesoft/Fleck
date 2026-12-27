import base64
from contextlib import redirect_stderr
import hashlib
import io
from pathlib import Path
import plistlib
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "Scripts/fleck-stable-update-package.py"
MODULE = runpy.run_path(str(SCRIPT))
KEY = base64.b64encode(bytes.fromhex(
    "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"
)).decode()
SYNTHETIC_INGESTION_TOKEN = "phc_" + "synthetic-fixture"


class StableUpdatePackagingTests(unittest.TestCase):
    def summary(self):
        return MODULE["release_summary"](
            "1.13.0",
            "# Fleck 1.13.0\n\n## In-app summary\n\n### Capture and write\n\n"
            "- One change & another\n- Another change\n\n## Fixes\n- Not in the app\n",
        )

    def stamp(self, **overrides):
        args = dict(
            version="1.13.0", source="a" * 40, tree="b" * 40, number=10204,
            build_id="730d6db4-a83b-4b29-ab77-2beb8a60ac8c", build_date="2026-11-30T15:00:00Z",
            public_key=KEY, team_id="AB12CD34EF",
        )
        return MODULE["stable_stamp"](**(args | overrides))

    def test_stable_mode_refuses_missing_signing_inputs_before_packaging(self):
        for mode in ("stamp", "package"):
            with self.subTest(mode=mode):
                process = subprocess.run(
                    [sys.executable, str(SCRIPT), mode, "--app", "unused"],
                    capture_output=True, text=True, check=False,
                )
                self.assertNotEqual(0, process.returncode)
                self.assertIn("--public-key", process.stderr)
                self.assertIn("--team-id", process.stderr)

    def test_stable_stamp_uses_public_provenance_and_default_off_policy(self):
        info = self.stamp()
        self.assertEqual("public-stable", info["FleckBuildFlavor"])
        self.assertEqual("1.13.0", info["CFBundleShortVersionString"])
        self.assertEqual("2.2.3", info["CFBundleVersion"])
        self.assertEqual("https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml",
                         info["SUFeedURL"])
        self.assertIs(info["FleckDevelopmentAccess"], False)
        self.assertIs(info["SUEnableAutomaticChecks"], False)
        self.assertIs(info["SUAutomaticallyUpdate"], False)
        self.assertIs(info["SURequireSignedFeed"], True)
        self.assertIs(info["SUVerifyUpdateBeforeExtraction"], True)
        self.assertEqual(0, info["SUSignedFeedFailureExpirationInterval"])
        self.assertFalse(MODULE["PRIVATE_FIELDS"].intersection(info))

    def test_ad_hoc_profile_uses_the_same_signed_update_stamp_without_a_team(self):
        self.assertEqual(self.stamp(), self.stamp(team_id=None, signing_profile="ad-hoc"))
        for overrides in (
            {"team_id": "AB12CD34EF"}, {"team_id": ""}, {"public_key": ""},
            {"public_key": KEY + "="}, {"signing_profile": "adhoc"},
        ):
            with self.subTest(overrides=overrides), self.assertRaises(ValueError):
                self.stamp(**({"team_id": None, "signing_profile": "ad-hoc"} | overrides))

    def test_telemetry_stamp_accepts_only_a_project_ingestion_token(self):
        self.assertFalse(MODULE["ANALYTICS_FIELDS"].intersection(self.stamp()))
        self.assertEqual(
            self.stamp() | {"FleckPostHogProjectToken": SYNTHETIC_INGESTION_TOKEN, "FleckPostHogRegion": "us"},
            self.stamp(analytics_token=SYNTHETIC_INGESTION_TOKEN),
        )
        for token in ("", "phx_" + "personal-fixture", "phc_", "phc_invalid token", "phc_nönascii"):
            with self.subTest(token=token), self.assertRaisesRegex(ValueError, "project ingestion token") as raised:
                self.stamp(analytics_token=token)
            if token:
                self.assertNotIn(token, str(raised.exception))

    def test_public_plist_telemetry_must_exactly_match_the_expected_stamp(self):
        check = MODULE["validate_public_plist"]
        base = dict(CFBundleIdentifier="com.harryjin.fleck", CFBundleExecutable="Fleck",
                    FleckAppleDictationOnly=True)
        expected = self.stamp(analytics_token=SYNTHETIC_INGESTION_TOKEN)
        configured = base | expected
        check(base)
        check(configured, expected)
        with self.assertRaisesRegex(ValueError, "telemetry configuration"):
            check(configured)
        for info in (
            base,
            base | {"FleckPostHogProjectToken": SYNTHETIC_INGESTION_TOKEN},
            base | {"FleckPostHogRegion": "us"},
            configured | {"FleckPostHogRegion": "eu"},
            configured | {"FleckPostHogProjectToken": "phc_" + "another-fixture"},
        ):
            with self.subTest(info=info), self.assertRaisesRegex(ValueError, "telemetry configuration"):
                check(info, expected)

    def test_invalid_profile_arguments_do_not_read_the_checkout_or_stage(self):
        main = MODULE["main"]
        for mode, flags in (
            ("stamp", []),
            ("package", ["--team-id", "bad-team"]),
            ("stamp", ["--signing-profile", "adhoc"]),
            ("stamp", ["--signing-prof", "ad-hoc"]),
            ("stamp", ["--signing-profile", "developer-id", "--signing-profile", "ad-hoc"]),
            ("stamp", ["--signing-profile", "ad-hoc", "--team-id", ""]),
            ("stamp", ["--signing-profile", "ad-hoc", "--output", "unused"]),
            ("stamp", ["--signing-profile", "ad-hoc"]),
            ("package", ["--signing-profile", "ad-hoc"]),
            ("stamp-notes", ["--signing-profile", "developer-id"]),
            ("stamp-notes", ["--signing-profile", "ad-hoc"]),
        ):
            has_key = mode != "stamp-notes" and (mode, flags) != ("stamp", ["--signing-profile", "ad-hoc"])
            argv = [
                str(SCRIPT), mode, "--app", "unused", "--source-commit", "a" * 40,
                "--build-number", "10204", *flags,
            ]
            if mode != "stamp-notes":
                argv += ["--build-id", "730d6db4-a83b-4b29-ab77-2beb8a60ac8c",
                         "--build-date", "2026-11-30T15:00:00Z"]
            if has_key:
                argv += ["--public-key", KEY]
            with self.subTest(mode=mode, flags=flags), patch.object(sys, "argv", argv), redirect_stderr(io.StringIO()), \
                    patch.dict(main.__globals__, {"run": lambda *_: self.fail("accessed checkout")}), \
                    self.assertRaises((SystemExit, ValueError)):
                main()

    def test_stable_stamp_rejects_bad_inputs(self):
        for fields in (
            {"public_key": ""}, {"public_key": KEY + "="}, {"team_id": ""},
            {"version": "1.13.0-beta.1"}, {"version": "01.13.0"},
            {"source": "a" * 39}, {"number": 0}, {"number": 99_990_001},
            {"build_id": "not-a-uuid"}, {"build_date": "2026-11-30T15:00:00-08:00"},
        ):
            with self.subTest(fields=fields):
                with self.assertRaises(ValueError):
                    self.stamp(**fields)

    def test_public_plist_does_not_admit_private_or_transport_overrides(self):
        valid = dict(CFBundleIdentifier="com.harryjin.fleck", CFBundleExecutable="Fleck",
                     FleckAppleDictationOnly=True)
        MODULE["validate_public_plist"](valid)
        for key, value in (
            ("CFBundleIdentifier", "com.example.preview"), ("FleckAppleDictationOnly", False),
            ("FleckAppleDictationOnly", 1), ("FleckBaselineRecordID", "private"),
            ("SUPublicDSAKey", "legacy"), ("FleckAnalyticsChannel", "qa"), ("NSAppTransportSecurity", {}),
        ):
            with self.subTest(key=key):
                with self.assertRaises(ValueError):
                    MODULE["validate_public_plist"](valid | {key: value})

    def test_tracked_bundle_has_policy_but_no_production_configuration(self):
        info = plistlib.loads((REPO / "Sources/FleckApp/Info.plist").read_bytes())
        self.assertNotIn("SUFeedURL", info)
        self.assertNotIn("SUPublicEDKey", info)
        self.assertFalse(MODULE["ANALYTICS_FIELDS"].intersection(info))
        for key, value in MODULE["POLICY"].items():
            self.assertIs(type(info[key]), type(value))
            self.assertEqual(info[key], value)

    def test_sparkle_linkage_requires_a_single_app_relative_dependency(self):
        check = MODULE["validate_sparkle_linkage"]
        expected = "@executable_path/../Frameworks/Sparkle.framework/Versions/B/Sparkle"

        def linkage(*names):
            return "/stage/Fleck:\n" + "\n".join(
                f"\t{name} (compatibility version 1.0.0, current version 2.10.0)" for name in names
            )

        check(linkage(expected, "/usr/lib/libSystem.B.dylib"))
        for names in (
            ("/build cache/Sparkle.framework/Versions/B/Sparkle",),
            ("@rpath/Sparkle.framework/Versions/B/Sparkle",),
            (expected, "/build cache/Sparkle.framework/Versions/B/Sparkle"),
            ("/usr/lib/libSystem.B.dylib",),
        ):
            with self.subTest(names=names):
                with self.assertRaises(ValueError):
                    check(linkage(*names))

    def test_versioned_markdown_has_one_bounded_plain_text_summary(self):
        self.assertEqual(self.summary(), {
            "version": "1.13.0", "title": "Capture and write",
            "bullets": ["One change & another", "Another change"],
        })
        for section in (
            "", "## in-app summary\n### Title\n- Valid",
            "## In-app summary\n### Title\n- Only\n## In-app summary\n### More\n- Other",
            "## In-app summary\n### Title\n- [link](https://example.invalid)",
            "## In-app summary\n### Title\n- One\n- Two\n- Three\n- Four",
            "## In-app summary\n### Title\n- First line\n  Second line",
            "## In-app summary\n### Title\n- " + "a" * 241,
        ):
            with self.subTest(section=section), self.assertRaises(ValueError):
                MODULE["release_summary"]("1.13.0", section)

    def test_notes_only_admits_only_public_stages_and_never_restamps_plist(self):
        main = MODULE["main"]
        commit = "a" * 40
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)
            notes = repo / "docs/release-notes/1.13.0.md"
            notes.parent.mkdir(parents=True)
            notes.write_text("## In-app summary\n### Release\n- A change\n")
            (repo / "VERSION").write_text("1.13.0\n")
            app = repo / "Fleck 1.13.0 Build 10204.app"
            resource = app / MODULE["NOTES_PATH"]
            resource.parent.mkdir(parents=True)
            plist = app / "Contents/Info.plist"
            public_info = dict(
                CFBundleIdentifier="com.harryjin.fleck", CFBundleExecutable="Fleck",
                FleckAppleDictationOnly=True, CFBundleShortVersionString="1.13.0",
                FleckVersion="1.13.0", CFBundleVersion="2.2.3", FleckBuildFlavor="public-stable",
            )
            commands = {
                ("rev-parse", "HEAD"): commit,
                ("rev-parse", "refs/remotes/origin/main"): commit,
                ("status", "--porcelain"): "",
                ("remote", "get-url", "origin"): "https://github.com/elevatesoft/Fleck.git",
                ("rev-parse", "HEAD^{tree}"): "b" * 40,
            }
            argv = [str(SCRIPT), "stamp-notes", "--app", str(app),
                    "--source-commit", commit, "--build-number", "10204"]
            with patch.object(sys, "argv", argv), patch.dict(main.__globals__, {
                "SCRIPTS": repo / "Scripts", "run": lambda *args: commands[args[3:]],
            }):
                for overrides in (
                    {"FleckDevelopmentAccess": True}, {"FleckDevelopmentAccess": "false"},
                    {"FleckDevelopmentAccess": 0}, {"SUPublicEDKey": KEY},
                    {"SUFeedURL": "https://example.invalid/feed"},
                ):
                    with self.subTest(overrides=overrides):
                        resource.unlink(missing_ok=True)
                        before = plistlib.dumps(public_info | overrides)
                        plist.write_bytes(before)
                        with self.assertRaises(ValueError):
                            main()
                        self.assertFalse(resource.exists())
                        self.assertEqual(before, plist.read_bytes())
                for overrides in ({}, {"FleckDevelopmentAccess": False}):
                    before = plistlib.dumps(public_info | overrides)
                    plist.write_bytes(before)
                    main()
                    self.assertTrue(resource.exists())
                    self.assertEqual(before, plist.read_bytes())
                    resource.unlink()

    def test_summary_is_immutable_and_verified_against_source(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Synthetic.app"
            resource = app / MODULE["NOTES_PATH"]
            resource.parent.mkdir(parents=True)
            summary = self.summary()
            with self.assertRaisesRegex(ValueError, "missing or mismatched"):
                MODULE["validate_summary"](app, summary)
            (app / "Contents/_CodeSignature").mkdir()
            with self.assertRaisesRegex(ValueError, "unsigned stage"):
                MODULE["write_summary"](app, summary)
            (app / "Contents/_CodeSignature").rmdir()
            MODULE["write_summary"](app, summary)
            MODULE["validate_summary"](app, summary)
            with self.assertRaises(FileExistsError):
                MODULE["write_summary"](app, summary)
            resource.write_text("{}")
            with self.assertRaisesRegex(ValueError, "missing or mismatched"):
                MODULE["validate_summary"](app, summary)

    @unittest.skipUnless(sys.platform == "darwin", "uses the macOS archive tool")
    def test_package_preserves_local_name_and_reports_exact_tagged_asset(self):
        package = MODULE["package"]
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "Fleck 1.13.0 Build 10204"
            app = output / (output.name + ".app")
            (app / "Contents/Resources").mkdir(parents=True)
            summary = self.summary()
            MODULE["write_summary"](app, summary)
            with patch.dict(package.__globals__, {"validate_signed_app": lambda *_: None}):
                receipt = package(app, output, self.stamp(), "AB12CD34EF", output.name, summary)
                with self.assertRaisesRegex(ValueError, "refusing to overwrite"):
                    package(app, output, self.stamp(), "AB12CD34EF", output.name, summary)
            archive = output / "Fleck 1.13.0 Build 10204-arm64.zip"
            self.assertEqual(archive.stat().st_size, receipt["length"])
            self.assertEqual(
                "https://github.com/elevatesoft/Fleck/releases/download/"
                "v1.13.0/Fleck.1.13.0.Build.10204-arm64.zip", receipt["assetURL"],
            )
            self.assertEqual({
                "fleck:summaryTitle": "Capture and write",
                "fleck:summary1": "One change & another",
                "fleck:summary2": "Another change",
            }, receipt["appcastSummary"])

    @unittest.skipUnless(sys.platform == "darwin", "uses macOS release validation tools")
    def test_ad_hoc_package_checks_real_mach_o_signatures_and_extracted_bytes(self):
        package = MODULE["package"]
        run = MODULE["run"]
        stamp = self.stamp(team_id=None, signing_profile="ad-hoc", analytics_token=SYNTHETIC_INGESTION_TOKEN)
        summary = self.summary()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / "Fleck 1.13.0 Build 10204"
            output.mkdir()
            app = root / (output.name + ".app")
            contents = app / "Contents"
            main = contents / "MacOS/Fleck"
            helper = contents / "SharedSupport/fleck-agent"
            framework = contents / "Frameworks/Sparkle.framework"
            sparkle = framework / "Versions/B"
            autoupdate = sparkle / "Autoupdate"
            resource = contents / "Resources/Synthetic.txt"

            def plist(path, identifier, executable, package_type, **fields):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(plistlib.dumps(dict(
                    CFBundleIdentifier=identifier, CFBundleExecutable=executable,
                    CFBundlePackageType=package_type, **fields,
                )))

            def sign(path, *flags):
                run("/usr/bin/codesign", "--force", "--sign", "-", *flags, path)

            def seal():
                sign(framework)
                sign(app)

            def create_package():
                return package(app, output, stamp, None, output.name, summary, "ad-hoc")

            leaf = root / "leaf.c"
            leaf.write_text("int main(void) { return 0; }\n")
            library = root / "library.c"
            library.write_text("int synthetic(void) { return 0; }\n")
            host = root / "host.c"
            host.write_text("int synthetic(void); int main(void) { return synthetic(); }\n")
            plist(contents / "Info.plist", "com.harryjin.fleck", "Fleck", "APPL",
                  FleckAppleDictationOnly=True, **stamp)
            plist(sparkle / "Resources/Info.plist", "org.sparkle-project.Sparkle", "Sparkle", "FMWK",
                  CFBundleShortVersionString="2.10.0")
            (framework / "Versions/Current").symlink_to("B")
            for name in ("Headers", "Modules", "PrivateHeaders"):
                (sparkle / name).mkdir()
            (sparkle / "XPCServices").mkdir()
            for name in ("Autoupdate", "Headers", "Modules", "PrivateHeaders", "Resources",
                         "Sparkle", "Updater.app", "XPCServices"):
                (framework / name).symlink_to(f"Versions/Current/{name}")
            resource.parent.mkdir()
            resource.write_text("sealed resource\n")
            MODULE["write_summary"](app, summary)
            helper.parent.mkdir()
            main.parent.mkdir()
            run("/usr/bin/clang", "-arch", "arm64", leaf, "-o", helper)
            run("/usr/bin/clang", "-arch", "arm64", "-arch", "x86_64", leaf, "-o", autoupdate)
            install_name = "@executable_path/../Frameworks/Sparkle.framework/Versions/B/Sparkle"
            run("/usr/bin/clang", "-arch", "arm64", "-dynamiclib", library,
                "-Wl,-install_name," + install_name, "-o", sparkle / "Sparkle")
            run("/usr/bin/clang", "-arch", "arm64", host, sparkle / "Sparkle", "-o", main)
            for bundle, binary, identifier, kind in (
                ("Updater.app", "Updater", "org.sparkle-project.Sparkle.Updater", "APPL"),
                ("XPCServices/Downloader.xpc", "Downloader", "org.sparkle-project.DownloaderService", "XPC!"),
                ("XPCServices/Installer.xpc", "Installer", "org.sparkle-project.InstallerLauncher", "XPC!"),
            ):
                bundle = sparkle / bundle
                plist(bundle / "Contents/Info.plist", identifier, binary, kind)
                executable = bundle / "Contents/MacOS" / binary
                executable.parent.mkdir()
                shutil.copy2(helper, executable)
                sign(bundle)
            sign(helper, "--identifier", "com.harryjin.fleck.agent")
            sign(autoupdate)
            seal()

            archive = output / (output.name + "-arm64.zip")
            with patch.dict(package.__globals__, {
                "run": lambda *args: "" if args[0] == REPO / "Scripts/check-release-size.sh" else run(*args),
            }):
                without_telemetry = self.stamp(team_id=None, signing_profile="ad-hoc")
                with self.assertRaisesRegex(ValueError, "telemetry configuration"):
                    package(app, output, without_telemetry, None, output.name, summary, "ad-hoc")
                with self.assertRaises(subprocess.CalledProcessError) as developer_id_failure:
                    package(app, output, stamp, "AB12CD34EF", output.name, summary)
                self.assertIn("certificate leaf", " ".join(map(str, developer_id_failure.exception.cmd)))
                self.assertFalse(archive.exists())
                receipt = create_package()
                self.assertNotIn(SYNTHETIC_INGESTION_TOKEN, str(receipt))
                self.assertEqual("ad-hoc", receipt["appCodeSigning"])
                self.assertIs(receipt["appNotarized"], False)
                self.assertEqual(archive.stat().st_size, receipt["length"])
                self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(), receipt["sha256"])
                with self.assertRaisesRegex(ValueError, "refusing to overwrite"):
                    create_package()
                archive.unlink()

                autoupdate.chmod(0o644)
                run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
                with self.assertRaisesRegex(ValueError, "unexpected execute permissions"):
                    create_package()
                self.assertFalse(archive.exists())
                autoupdate.chmod(0o755)

                foreign_link = resource.with_name("unexpected-link")
                foreign_link.symlink_to("Synthetic.txt")
                with self.assertRaisesRegex(ValueError, "unexpected app bundle symlink"):
                    create_package()
                foreign_link.unlink()
                rogue_code = resource.with_name("unexpected-code")
                shutil.copyfile(helper, rogue_code)
                with self.assertRaisesRegex(ValueError, "unexpected executable content"):
                    create_package()
                rogue_code.unlink()

                run("/usr/bin/install_name_tool", "-change", install_name, "@rpath/Sparkle.framework/Sparkle", main)
                sign(app)
                with self.assertRaisesRegex(ValueError, "link Sparkle directly"):
                    create_package()
                run("/usr/bin/install_name_tool", "-change", "@rpath/Sparkle.framework/Sparkle", install_name, main)
                sign(app)

                for field, value in (
                    ("FleckAppleDictationOnly", False), ("FleckSourceTree", "c" * 40),
                    ("CFBundleVersion", "2.2.4"), ("SURequireSignedFeed", False),
                ):
                    info_path = contents / "Info.plist"
                    original = info_path.read_bytes()
                    info_path.write_bytes(plistlib.dumps(plistlib.loads(original) | {field: value}))
                    sign(app)
                    with self.subTest(field=field), self.assertRaises(ValueError):
                        create_package()
                    info_path.write_bytes(original)
                sign(app)

                original = autoupdate.read_bytes()
                for signature in ("corrupt", "missing"):
                    if signature == "corrupt":
                        autoupdate.write_bytes(original[:-1])
                    else:
                        run("/usr/bin/codesign", "--remove-signature", autoupdate)
                    with self.subTest(signature=signature), self.assertRaises(subprocess.CalledProcessError):
                        create_package()
                    self.assertFalse(archive.exists())
                    autoupdate.write_bytes(original)
                shutil.copyfile("/usr/bin/true", autoupdate)
                seal()
                with self.assertRaisesRegex(ValueError, "expected ad-hoc signing with no Team ID"):
                    create_package()
                self.assertFalse(archive.exists())
                autoupdate.write_bytes(original)
                seal()

                def alter_extraction(*args):
                    if args[0] == REPO / "Scripts/check-release-size.sh":
                        return ""
                    result = run(*args)
                    if args[:3] == ("/usr/bin/ditto", "-x", "-k"):
                        extracted = args[-1] / app.name
                        (extracted / resource.relative_to(app)).write_text("different sealed resource\n")
                        sign(extracted)
                    return result

                with patch.dict(package.__globals__, {"run": alter_extraction}), \
                        self.assertRaisesRegex(ValueError, "extracted app differs"):
                    create_package()
                self.assertFalse(archive.exists())


if __name__ == "__main__":
    unittest.main()
