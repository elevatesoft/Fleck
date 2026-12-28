import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/ci-shards.py"
GRAPHS = ("ordinary", "repeat", "enhanced")
BACKLINKS = "FleckAppTests.ExampleSuite/NotesPanelBacklinksPopoverReclaimsEditorSpace()"
OTHER_BACKLINKS = "FleckAppTests.NotesPanelBacklinksPopoverReclaimsEditorSpace()"
SUITES = (
    [f"FleckAppTests.ExampleSuite/test{i}(mode:)" for i in range(13)],
    [f"FleckAppTests.ExampleSuite/Nested/check{i}()" for i in range(6)],
    [f"FleckCoreTests.check{i}()" for i in range(8)],
)
ORDINARY = [BACKLINKS, *(test for suite in SUITES for test in suite)]
ENHANCED = ORDINARY + ["FleckAppTests.EnhancedSuite/extra()"]
IDENTITY = {
    "GITHUB_SHA": "a" * 40,
    "GITHUB_RUN_ID": "1234",
    "GITHUB_RUN_ATTEMPT": "2",
}


def cli(*arguments, identity=IDENTITY):
    env = os.environ.copy()
    for key in IDENTITY:
        env.pop(key, None)
    env.update(identity)
    return subprocess.run(
        [sys.executable, "-B", str(SCRIPT), *map(str, arguments)],
        env=env, text=True, capture_output=True,
    )


def write_ids(path, identifiers):
    path.write_text("".join(f"{identifier}\n" for identifier in identifiers), encoding="utf-8")


def prepare_selection(root, identifiers, graph, index):
    listing, selected = root / "discovery.txt", root / "selected.txt"
    write_ids(listing, identifiers)
    return listing, selected, cli(
        "select", "--list", listing, "--graph", graph, "--index", index, "--out", selected,
    )


def record(listing, selected, graph, index, out, **options):
    return cli(
        "record", "--list", listing, "--selected", selected, "--graph", graph,
        "--index", index, "--out", out, **options,
    )


class SelectionTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def test_stable_disjoint_complete_and_stratified(self):
        shards = []
        for index in range(5):
            _, selected, result = prepare_selection(self.root, ORDINARY, "ordinary", index)
            self.assertEqual(result.returncode, 0, result.stderr)
            contents = selected.read_text(encoding="utf-8")
            shards.append(set(contents.splitlines()))
            _, selected, result = prepare_selection(
                self.root, reversed(ORDINARY), "repeat", index,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(selected.read_text(encoding="utf-8"), contents)
        self.assertEqual(set.union(*shards), set(ORDINARY) - {BACKLINKS})
        self.assertEqual(sum(map(len, shards)), len(ORDINARY) - 1)
        for suite in SUITES:
            self.assertGreater(sum(bool(shard.intersection(suite)) for shard in shards), 1)

    def test_long_outlier_is_isolated_and_small_valid_inventory_fills_every_shard(self):
        outlier = "FleckAppTests.formattingBarAdaptsOneReachableCommandSurfaceAtSupportedWidths(chrome:)"
        for inventory in (ORDINARY + [outlier], ORDINARY[:5] + [outlier]):
            with self.subTest(size=len(inventory)):
                shards = []
                for index in range(5):
                    _, selected, result = prepare_selection(self.root, inventory, "ordinary", index)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    shards.append(set(selected.read_text(encoding="utf-8").splitlines()))
                self.assertIn({outlier}, shards)
                self.assertTrue(shards[0])
                self.assertEqual(set.union(*shards), set(inventory) - {BACKLINKS})

    def test_select_rejects_invalid_discovery_and_empty_shard(self):
        for identifiers, error in (
            ([], "nonempty"),
            (ORDINARY + [ORDINARY[1]], "duplicate"),
            (ORDINARY + [BACKLINKS], "duplicate"),
            (ORDINARY[1:], "exactly one Backlinks"),
            (ORDINARY + [OTHER_BACKLINKS], "exactly one Backlinks"),
            (ORDINARY + ["not an identifier"], "invalid test identifier"),
            (ORDINARY + [""], "invalid test identifier"),
            (ORDINARY[:2], "empty shard"),
            (ORDINARY[:5], "empty shard"),
        ):
            with self.subTest(error=error, size=len(identifiers)):
                _, selected, result = prepare_selection(self.root, identifiers, "ordinary", 0)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(error, result.stderr)
                self.assertFalse(selected.exists())

    def test_record_rejects_wrong_selection_and_missing_identity(self):
        out = self.root / "receipt.json"
        listing, selected, result = prepare_selection(self.root, ORDINARY, "ordinary", 0)
        self.assertEqual(result.returncode, 0, result.stderr)
        for identity in ({}, dict(IDENTITY, GITHUB_SHA="a" * 39),
                         dict(IDENTITY, GITHUB_RUN_ATTEMPT="0")):
            with self.subTest(identity=identity):
                result = record(listing, selected, "ordinary", 0, out, identity=identity)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("invalid or missing", result.stderr)
                self.assertFalse(out.exists())
        result = record(listing, selected, "ordinary", 1, out)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("selection does not match", result.stderr)
        self.assertFalse(out.exists())
        with selected.open("a", encoding="utf-8") as stream:
            stream.write(f"{BACKLINKS}\n")
        result = record(listing, selected, "ordinary", 0, out)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("selection does not match", result.stderr)
        self.assertFalse(out.exists())

    def test_select_rejects_unknown_graph_or_out_of_range_index(self):
        for graph, index in (("other", 0), ("ordinary", -1), ("ordinary", 5)):
            with self.subTest(graph=graph, index=index):
                _, selected, result = prepare_selection(self.root, ORDINARY, graph, index)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse(selected.exists())


class ProofTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        fixture = tempfile.TemporaryDirectory()
        cls.addClassCleanup(fixture.cleanup)
        root = Path(fixture.name)
        cls.control = root / "receipts"
        for graph in GRAPHS:
            bucket = cls.control / graph
            bucket.mkdir(parents=True)
            for index in range(5):
                cls.create_receipt(root, graph, index, bucket / f"{index}.json")

    @staticmethod
    def create_receipt(root, graph, index, out, identifiers=None):
        if identifiers is None:
            identifiers = ENHANCED if graph == "enhanced" else ORDINARY
        listing, selected, result = prepare_selection(root, identifiers, graph, index)
        if result.returncode != 0:
            raise AssertionError(result.stderr)
        result = record(listing, selected, graph, index, out)
        if result.returncode != 0:
            raise AssertionError(result.stderr)

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.receipts = self.root / "receipts"
        shutil.copytree(self.control, self.receipts)
        self.first = self.receipts / "ordinary/0.json"

    def check_proof(self, error=None, **options):
        result = cli("verify", "--dir", self.receipts, **options)
        if error is None:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)

    def test_all_receipts_and_explicit_backlinks_assignment(self):
        self.check_proof()
        self.check_proof(identity={})
        for graph in GRAPHS:
            for index in range(5):
                path = self.receipts / graph / f"{index}.json"
                receipt = json.loads(path.read_text(encoding="utf-8"))
                self.assertEqual(receipt["canonical_ids"],
                                 sorted(ENHANCED if graph == "enhanced" else ORDINARY))
                self.assertEqual(receipt["backlinks"], [BACKLINKS] if index == 0 else [])
                self.assertNotIn(BACKLINKS, receipt["selected_ids"])

    def test_missing_or_duplicate_graph_index(self):
        duplicate = self.receipts / "enhanced/duplicate.json"
        shutil.copyfile(self.first, duplicate)
        self.check_proof("duplicate receipt")
        duplicate.unlink()
        self.first.unlink()
        self.check_proof("missing receipts")

    def test_malformed_json_duplicate_keys_and_schema(self):
        for contents, error in (
            ("{", "Expecting"),
            ('{"index": 0, "index": 1}', "duplicate JSON field"),
            ("[]", "invalid receipt fields"),
            ('{"unexpected": 1}', "invalid receipt fields"),
        ):
            with self.subTest(contents=contents):
                self.first.write_text(contents, encoding="utf-8")
                self.check_proof(error)

    def test_wrong_receipt_identity_and_assignments(self):
        base = json.loads(self.first.read_text(encoding="utf-8"))
        other = sorted(set(ORDINARY[1:]) - set(base["selected_ids"]))[0]
        for change, error in (
            ({"source_sha": "b" * 40}, "source or run mismatch"),
            ({"run_id": "3456"}, "source or run mismatch"),
            ({"run_attempt": "3"}, "source or run mismatch"),
            ({"index": False}, "invalid receipt graph or index"),
            ({"selected_ids": sorted([other, *base["selected_ids"][1:]])}, "wrong slice"),
            ({"backlinks": []}, "wrong slice"),
            ({"canonical_ids": list(reversed(base["canonical_ids"]))}, "not sorted"),
        ):
            with self.subTest(change=change):
                self.first.write_text(json.dumps(dict(base, **change)), encoding="utf-8")
                self.check_proof(error)

    def test_consistent_receipts_from_another_attempt_fail_on_github(self):
        self.check_proof("source or run mismatch", identity=dict(IDENTITY, GITHUB_RUN_ATTEMPT="9"))

    def test_discovery_mismatch_within_graph_and_between_ordinary_graphs(self):
        self.create_receipt(self.root, "ordinary", 0, self.first, ENHANCED)
        self.check_proof("inconsistent discovery")
        for index in range(1, 5):
            self.create_receipt(
                self.root, "ordinary", index, self.receipts / "ordinary" / f"{index}.json", ENHANCED,
            )
        self.check_proof("ordinary and repeat inventories differ")


if __name__ == "__main__":
    unittest.main()
