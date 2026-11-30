import copy
from pathlib import Path
import runpy
import tempfile
import unittest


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

    def test_manual_plist_disables_updater_and_development_without_losing_identity(self):
        plist = MANUAL["manual_plist"](self.plist, self.identity)
        self.assertIs(plist["FleckAppleDictationOnly"], True)
        self.assertIs(plist["FleckDevelopmentAccess"], False)
        self.assertEqual(plist["CFBundleShortVersionString"], "1.13.0")
        self.assertEqual(plist["CFBundleVersion"], "1.3.57")
        self.assertEqual(plist["FleckSourceCommit"], self.commit)
        self.assertFalse(any(key.startswith("SU") for key in plist))
        for key in ("SUFeedURL", "SUPublicEDKey", "NSAppTransportSecurity"):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "no updater configuration"):
                MANUAL["manual_plist"]({**self.plist, key: "fixture"}, self.identity)

    def test_link_map_requires_audited_library_set(self):
        with tempfile.TemporaryDirectory() as temp:
            link_map = Path(temp) / "helper.map"
            entries = "/objects/MCP.build/MCP.o\n/objects/FleckAgentBridge.build/Main.o\n"
            link_map.write_text(entries)
            MANUAL["check_link_maps"]([link_map], ("MCP",))
            with self.assertRaisesRegex(ValueError, "missing expected"):
                MANUAL["check_link_maps"]([link_map], ("MCP", "EventSource"))
            link_map.write_text(entries + "/objects/UnexpectedLibrary.build/Code.o\n")
            with self.assertRaisesRegex(ValueError, "unaudited module"):
                MANUAL["check_link_maps"]([link_map], ("MCP",))


if __name__ == "__main__":
    unittest.main()
