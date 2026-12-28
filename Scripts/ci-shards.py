#!/usr/bin/env python3

import argparse
import json
import os
from pathlib import Path
import re


GRAPHS = ("ordinary", "repeat", "enhanced")
SHARD_COUNT = 5
BACKLINKS_CENTISECONDS = 4500
DEFAULT_CENTISECONDS = 15
SLOW_TEST_SECONDS = {
    "FleckAppTests.formattingBarAdaptsOneReachableCommandSurfaceAtSupportedWidths(chrome:)": 149,
    "FleckAppTests.hostedMenuResizeReleaseAcrossBothThresholdsKeepsScrollGeometry(widthBudget:)": 39,
    "FleckAppTests.MonochromeSolidNotesTests/darkWorkspaceSearchCloseEscapeAndOutsideClickRestoreTheEditor(_:width:)": 35,
    "FleckAppTests.MonochromeSolidNotesTests/shiftedInlineHostsKeepFreshLayoutAfterTypingAndUndo()": 34,
    "FleckAppTests.MonochromeSolidNotesTests/insertedTablesAppearAsEditableGridsInTheNote(_:)": 29,
    "FleckAppTests.hostedMenuResizeRepeatedReversalsAndCrossingsPreserveScrollGeometry(widthBudget:)": 21,
    "FleckAppTests.MonochromeSolidNotesTests/savedInlineChartStaysInItsOwnNoteWithoutTools(_:)": 18,
    "FleckAppTests.MonochromeSolidNotesTests/darkToolsShortcutReturnsTypingToOwningWindow(_:)": 18,
    "FleckAppTests.MonochromeSolidNotesTests/updateBannerUsesOneSessionAcrossNativeNotesAndSettings()": 17,
    "FleckAppTests.MonochromeSolidNotesTests/notesDataToolsUseTheSameNativePathAtWideAndCompactWidths(_:)": 16,
    "FleckAppTests.AgentEventSubscriptionTests/pendingCapacityIsBoundedPerProfileAndAcrossTheStore()": 15,
    "FleckAppTests.ThemeSurfacePropagationTests/hostedNotesShowContinuousWallpaperWithoutOverridingAccessibility(chrome:pinned:)": 15,
    "FleckAppTests.MonochromeSolidNotesTests/insertedInlineChartHidesItsMetadataThroughTypingUndoAndReopen()": 13,
    "FleckAppTests.WorkspaceSearchHostingTests/WorkspaceSearchHostingRepeatedPointerInputUsesApplicationDispatch()": 12,
    "FleckAppTests.parakeetPackagerRejectsIncompleteOrAmbiguousGemmaRuntime(_:)": 12,
    "FleckAppTests.AgentsSettingsPaperParityRendersMonochromeStates()": 11,
    "FleckAppTests.hostedStripsCrossOverflowOneAtATimeAndSurviveASafeAreaChange()": 11,
    "FleckAppTests.AgentEventOutboxTests/capacityPausesAtTheFirstUnqueuedEligibleRecord()": 11,
    "FleckAppTests.MonochromeSolidNotesTests/colorSplitButtonsPaintPickReapplyDismissAndLeaveNoHighlightSeam(_:)": 10,
    "FleckAppTests.SaveFeedbackViewTests/savedConfirmationRendersAfterIdleAndHides(reduceMotion:)": 10,
    "FleckAppTests.cachedRoutingBoundsAggregateResourcesDeterministically()": 10,
    "FleckAppTests.toolbarFontSizeNativePromptAndEditLifecycle(width:)": 10,
    "FleckAppTests.settingsContentKeepsOpaquePaletteSurfacesUnderGlassAndAccessibilityOverrides()": 9,
    "FleckAppTests.toolbarDirectPickersAndPendingSizeSurviveMeasuredPrefixTransition()": 9,
}
IDENTIFIER = re.compile(
    r"[A-Za-z0-9_][A-Za-z0-9_-]*\.[A-Za-z0-9_][A-Za-z0-9_.-]*"
    r"(?:/[A-Za-z0-9_][A-Za-z0-9_.-]*)*\((?:[A-Za-z_][A-Za-z0-9_]*:)*\)"
)
BACKLINKS = re.compile(
    r"FleckAppTests\.(?:[^/]+/)?NotesPanelBacklinksPopoverReclaimsEditorSpace\([^)]*\)"
)
IDENTITY_FIELDS = {
    "source_sha": ("GITHUB_SHA", r"[0-9a-f]{40}"),
    "run_id": ("GITHUB_RUN_ID", r"[1-9][0-9]*"),
    "run_attempt": ("GITHUB_RUN_ATTEMPT", r"[1-9][0-9]*"),
}
RECEIPT_FIELDS = {
    "graph", "index", "canonical_ids", "selected_ids", "backlinks", *IDENTITY_FIELDS,
}


def validate_ids(identifiers):
    if not isinstance(identifiers, list) or not identifiers:
        raise ValueError("expected a nonempty list of test identifiers")
    for identifier in identifiers:
        if not isinstance(identifier, str) or not IDENTIFIER.fullmatch(identifier):
            raise ValueError("invalid test identifier")
    if len(set(identifiers)) != len(identifiers):
        raise ValueError("duplicate test identifier")
    return sorted(identifiers)


def read_ids(path):
    contents = path.read_text(encoding="utf-8")
    return validate_ids(contents.removesuffix("\n").split("\n") if contents else [])


def test_duration(identifier):
    seconds = SLOW_TEST_SECONDS.get(identifier)
    return DEFAULT_CENTISECONDS if seconds is None else 100 * seconds


def assignment_order(identifier):
    suite = identifier.rpartition("/")[0] or identifier.partition(".")[0]
    return -test_duration(identifier), suite, identifier


def shard_selection(canonical_ids, index):
    backlinks = [identifier for identifier in canonical_ids if BACKLINKS.fullmatch(identifier)]
    if len(backlinks) != 1:
        raise ValueError("expected exactly one Backlinks test")
    regular = [identifier for identifier in canonical_ids if identifier != backlinks[0]]
    if len(regular) < SHARD_COUNT:
        raise ValueError(f"empty shard: need at least {SHARD_COUNT} tests beyond Backlinks")

    shards = [[] for _ in range(SHARD_COUNT)]
    loads = [BACKLINKS_CENTISECONDS] + [0] * (SHARD_COUNT - 1)
    for identifier in sorted(regular, key=assignment_order):
        shard = min(range(SHARD_COUNT), key=lambda i: (bool(shards[i]), loads[i], i))
        shards[shard].append(identifier)
        loads[shard] += test_duration(identifier)
    return sorted(shards[index]), backlinks if index == 0 else []


def validate_identity(values):
    identity = {}
    for key, (env_name, pattern) in IDENTITY_FIELDS.items():
        value = values.get(key)
        if not isinstance(value, str) or not re.fullmatch(pattern, value):
            raise ValueError(f"invalid or missing {env_name}")
        identity[key] = value
    return identity


def github_identity(required=True):
    values = {key: os.environ.get(env_name) for key, (env_name, _) in IDENTITY_FIELDS.items()}
    if required or any(value is not None for value in values.values()):
        return validate_identity(values)
    return None


def unique_fields(pairs):
    fields = dict(pairs)
    if len(fields) != len(pairs):
        raise ValueError("duplicate JSON field")
    return fields


def read_receipt(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError("receipt path must be a regular file")
    receipt = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_fields)
    if not isinstance(receipt, dict) or receipt.keys() != RECEIPT_FIELDS:
        raise ValueError("invalid receipt fields")
    graph, index = receipt["graph"], receipt["index"]
    if graph not in GRAPHS or type(index) is not int or not 0 <= index < SHARD_COUNT:
        raise ValueError("invalid receipt graph or index")
    identity = validate_identity(receipt)
    canonical_ids = validate_ids(receipt["canonical_ids"])
    if canonical_ids != receipt["canonical_ids"]:
        raise ValueError("canonical test identifiers are not sorted")
    selected_ids, backlinks = shard_selection(canonical_ids, index)
    if receipt["selected_ids"] != selected_ids or receipt["backlinks"] != backlinks:
        raise ValueError("receipt has the wrong slice or Backlinks assignment")
    return graph, index, canonical_ids, identity


def verify(directory):
    if not directory.is_dir():
        raise ValueError("receipt directory does not exist")
    identity = github_identity(required=False)
    inventories = {}
    seen = set()
    for path in sorted(directory.rglob("*.json")):
        try:
            graph, index, canonical_ids, receipt_identity = read_receipt(path)
            if (graph, index) in seen:
                raise ValueError(f"duplicate receipt for {graph}/{index}")
            if identity is None:
                identity = receipt_identity
            if receipt_identity != identity:
                raise ValueError("receipt source or run mismatch")
            if inventories.setdefault(graph, canonical_ids) != canonical_ids:
                raise ValueError(f"inconsistent discovery in {graph}")
            seen.add((graph, index))
        except (OSError, ValueError, RecursionError) as error:
            raise ValueError(f"{path}: {error}") from error
    missing = [(graph, index) for graph in GRAPHS for index in range(SHARD_COUNT)
               if (graph, index) not in seen]
    if missing:
        slots = ", ".join(f"{graph}/{index}" for graph, index in missing)
        raise ValueError(f"missing receipts: {slots}. Re-run all jobs to collect one complete attempt.")
    if inventories["ordinary"] != inventories["repeat"]:
        raise ValueError("ordinary and repeat inventories differ")
    print(f"Verified {len(seen)} Swift test shard receipts")


def main():
    parser = argparse.ArgumentParser(description="Partition and prove Swift test discovery in CI")
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("select", "record"):
        command = commands.add_parser(name)
        command.add_argument("--list", type=Path, required=True)
        command.add_argument("--graph", choices=GRAPHS, required=True)
        command.add_argument("--index", type=int, choices=range(SHARD_COUNT), required=True)
        command.add_argument("--out", type=Path, required=True)
        if name == "record":
            command.add_argument("--selected", type=Path, required=True)
    commands.add_parser("verify").add_argument("--dir", type=Path, required=True)
    args = parser.parse_args()

    try:
        if args.command == "verify":
            verify(args.dir)
            return
        canonical_ids = read_ids(args.list)
        selected_ids, backlinks = shard_selection(canonical_ids, args.index)
        if args.command == "select":
            args.out.write_text("\n".join(selected_ids) + "\n", encoding="utf-8")
            return
        if read_ids(args.selected) != selected_ids:
            raise ValueError("selection does not match the expected shard")
        receipt = dict(
            graph=args.graph, index=args.index, canonical_ids=canonical_ids,
            selected_ids=selected_ids, backlinks=backlinks, **github_identity(),
        )
        args.out.write_text(json.dumps(receipt, sort_keys=True) + "\n", encoding="utf-8")
    except (OSError, ValueError) as error:
        parser.exit(1, f"error: {error}\n")


if __name__ == "__main__":
    main()
