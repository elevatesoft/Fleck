# Performance measurement harness

Status: **tooling only.** No benchmark has been run against the source in this
repository's public branches, and this document records no measurements,
budgets, or results. It describes the opt-in harness, the artifacts it emits,
and the operator-provided receipts it consumes.

This layer supplies benchmark collection and prebuilt-bundle validation. It does
not include a public paired-acceptance evaluator, and it ships no measured
budgets.

## Warning: public heads are unmeasured

The harness exists so a future release or candidate source can be measured on
one machine under one configuration. Nothing here establishes current
performance, and no number in a pull request description should be read as a
public measurement. Record the baseline source, configuration, build system,
Swift version and machine with any measured budget. To evaluate a candidate,
keep the baseline frozen and collect comparable candidate observations; do not
regenerate its budget from the candidate to make a failure pass. A receipt's
source label alone does not establish that two runs are comparable.

## What runs

`Tests/FleckPerformanceTests` is a dedicated test target that hosts real AppKit
work. Its benchmark cases are inert unless explicitly opted in; the eight
contract tests in `ForegroundPerformanceHarnessContractTests.swift` always run
and exercise the comparator and save-gate logic with synthetic values.

| Case family | Prefix | Work performed |
| --- | --- | --- |
| Hosted editor typing and selection | `editor.` | Real `NSTextView` typing, selection and caret formatting |
| Selected-content mutations | `state.` | Workspace mutation semantics at 10/100/1,000 notes |
| Note switching | `switch.identity.` | First mount and warm alternation between notes |
| Local store saves | `store.` | Save and full durable reload, including unchanged-file identity |
| App state commits | `commit.` | `AppState` durable commit only, not an end-to-end MCP request |

Each opt-in case runs one warmup and nine measured operations and emits one
`FLECK_PERF_RESULT <json>` line. The record contains the case ID, situation,
configuration, build system, Swift/macOS version, architecture, repetition and
warmup counts, error and correctness fields, median and p95 wall latency,
observed range, process CPU seconds and per-operation CPU, signpost counters,
and a baseline status of `not_configured`, `pass`, `fail` or `invalid`.

`Tests/FleckPerformanceTests/AgentCommandServiceDiagnosticTests.swift` is a
diagnostic that prints `FLECK_PERF_DIAGNOSTIC <json>` lines. It shares the
`FLECK_PERF_RUN` opt-in but produces no baseline decisions. The selector below
limits collection to the benchmark suite rather than also running diagnostics.

## Opt-in environment

All values are read from the test process environment, so the runner has to
forward them. `Scripts/run-swift-tests-with-appkit-host.sh` does this when
`FLECK_PERF_RUN` is set and derives the configuration and build-system fields
from its own arguments.

| Variable | Required | Meaning |
| --- | --- | --- |
| `FLECK_PERF_RUN` | yes | `1` enables the benchmark cases. Any other value leaves every case inert. |
| `FLECK_PERF_CONFIGURATION` | derived | Must equal the compiled configuration. The runner sets it from `FLECK_TEST_SWIFT_CONFIGURATION`. |
| `FLECK_PERF_BUILD_SYSTEM` | derived | `default`, `native`, `swiftbuild` or `xcode`. The runner sets it from `FLECK_TEST_SWIFT_BUILD_SYSTEM`. |
| `FLECK_PERF_SWIFT_VERSION` | yes | First line of `swift --version`; letters, digits, spaces and `.()+_-` only. |
| `FLECK_PERF_BASELINE_RECEIPT` | optional | Absolute path to a baseline receipt JSON. Unset means no baseline decision is made; the case's correctness checks still apply. |

A run that cannot satisfy the guard throws instead of silently measuring the
wrong configuration, so a mismatch is a visible failure, not a skipped case.

## Running the harness

The AppKit host runner takes `<package-root> <scratch-path-or-empty>
<anchored-test-identifier-regex>` and needs a selected target for a
configuration-labelled run:

```sh
FLECK_TEST_SWIFT_TARGET=FleckPerformanceTests \
FLECK_TEST_SWIFT_CONFIGURATION=release \
FLECK_TEST_SWIFT_BUILD_SYSTEM=swiftbuild \
FLECK_PERF_RUN=1 \
FLECK_PERF_SWIFT_VERSION="$(swift --version | head -n 1)" \
FLECK_PERF_BASELINE_RECEIPT=/absolute/path/to/receipt.json \
Scripts/run-nonempty-swift-tests.sh '^FleckPerformanceTests[./]ForegroundPerformanceTests[./].*$'
```

Omit `FLECK_PERF_*` entirely for an ordinary run: the harness target then only
executes its contract tests. Use `debug` and `release` builds separately; never
compare across configurations.

### Notes tab resize

Run the synthetic native resize sweep on the Mac with other builds idle:

```sh
FLECK_TEST_SWIFT_TARGET=FleckPerformanceTests \
FLECK_TEST_SWIFT_CONFIGURATION=release \
FLECK_TEST_SWIFT_BUILD_SYSTEM=swiftbuild \
FLECK_TAB_RESIZE_PERF=1 \
Scripts/run-nonempty-swift-tests.sh '^FleckPerformanceTests[.]([^/]+[/])?notesTabHostedResize[(][^)]*[)]$'
```

`candidate-window` measures the synchronous resize and layout of all Notes chrome
and the editor; `candidate-strip` measures the native tab host alone. Both cover
five sweeps after warmup with 6, 24, and 100 synthetic notes. Use
`FLECK_TAB_RESIZE_BASELINE=1` on a reference checkout carrying the same harness
to compare window timing. Neither metric measures presented frames. For hitch
profiling, supply `FLECK_TAB_RESIZE_PROFILE_PIPE` as an absolute path to a
scratch FIFO and attach Instruments' Animation Hitches template to the test
host PID emitted on it. The `note-tab-paced-resize` signpost bounds that pass.
The same pass reports main-run-loop display-link cadence separately. Delayed
callbacks are a pacing signal, not a count of dropped compositor frames.

## Baseline receipt

A baseline receipt is the frozen budget a run is compared against. It must
describe one configuration and carry exactly one entry per benchmark case:

| Field | Value |
| --- | --- |
| `schemaVersion` | `1` |
| `baselineSourceCommit` | 40-character hexadecimal baseline commit |
| `configuration` | `debug` or `release`, matching the run |
| `buildSystem` | `default`, `native`, `swiftbuild` or `xcode`, matching the run |
| `testabilityEnabled` | `true` for testable product builds |
| `cases` | One object per benchmark case ID; the set of `caseID` values must equal the harness's benchmark case set exactly |

Each `cases` entry carries the frozen limit for that case:

| Case field | Value |
| --- | --- |
| `caseID` | Benchmark case identifier, for example `store.one_note_save.notes.1000` |
| `baselineMedianMilliseconds` | Frozen median wall latency |
| `medianNoiseMarginMilliseconds` | Allowed margin above that median |
| `baselineP95Milliseconds` | Frozen p95 wall latency |
| `p95NoiseMarginMilliseconds` | Allowed margin above that p95 |
| `baselineProcessCPUSeconds` | Frozen process CPU for the measured operations |
| `cpuNoiseMarginSeconds` | Allowed margin above that CPU total |

Every numeric value must be non-negative. A receipt that is malformed,
mismatched by configuration or build system, missing a case, carrying an
unknown case ID, or using a negative or unrepresentable value reports `invalid`
rather than comparing partial data. Identify the measured baseline source in
the receipt; this repository does not ship a pre-measured budget.

## Prebuilt bundle validation

Rebuilding between comparable runs can change the compiled product even when
source is unchanged. To measure an already-built bundle instead of rebuilding,
set:

```sh
FLECK_PERF_PREBUILT_RECEIPT=/absolute/path/to/prebuilt-receipt.json
```

In that mode the runner does not invoke `swift build`. It calls
`Scripts/validate-perf-prebuilt.py --receipt … --package-root … --configuration
… --swift-version … --sdk-version … --scratch-path …`, which re-checks the
receipt's `packageRoot`, `sourceCommit`, `sourceTree`, `configuration`,
`buildSystem`, `testabilityEnabled`, `swiftVersion` and `sdkVersion`, then
verifies the product and test bundle layout under
`.build/out/Products/<Configuration>` and the recorded `harnessSHA256`,
`bootstrapWrapperSHA256` and `testBundleExecutableSHA256` digests.

Prebuilt mode is deliberately strict: it requires an explicit configuration, a
`FleckPerformanceTests` target, `swiftbuild`, an empty scratch path, and no
enhanced-candidate or Sparkle-free build selection. Any other combination is
rejected instead of falling back to a rebuild.

## CI coverage

For full CI, `detect-changes` checks the workflow contract, runner selection,
and AppKit preflight fixtures before requesting macOS runners. `macos-build`
still runs the tooling's contract tests:

- `python3 -B -m unittest discover -s Tests/Scripts -p test_validate_perf_prebuilt.py`
- `Tests/Scripts/prebuilt-perf-wrapper.test.sh`
- `python3 -B -m unittest discover -s Tests/Scripts -p test_appkit_preflight.py`
- `Scripts/test-nonempty-swift-test-runners.sh`

Most of these tests use isolated fixtures and toolchain shims. The full runner
contract also compiles and exercises the real AppKit host on macOS. Passing
these checks proves tooling behavior, not a performance result.

## Parallel CI trial

`CI Parallel Trial` does not replace the required `CI` workflow. It is one cold
pilot: attempt 1 of the draft pull request opening from
`capy/ci-parallel-pilot-14a07c253d` to `release-2.0.0` at
`14a07c253dfc91661c804ba744c8b6c9651a897b`, with both branches in the public
`elevatesoft/fleck` repository (ID `1310071245`). The full trial requests
**18 standard macOS jobs**. The normal PR workflow targets `main`, so it
does not run on this draft against the release branch.
Pushes to the PR, manual dispatches and reruns do not start another trial.

Each of the ordinary, independent repeat and Enhanced graphs gets five jobs.
Each job builds its own test bundle and lists its tests. The planner assigns
the longest measured tests first, estimating the remaining tests at 0.15 s
each. Its 24 weights are rounded mean seconds from the ordinary and Enhanced
graphs of [CI run 52055693475](https://github.com/elevatesoft/fleck/actions/runs/52055693475).
They affect scheduling only. New tests enter the partition automatically.
Shard zero runs Backlinks separately. Each job also runs the editor preflight,
then runs exact, bounded batches serially in fresh AppKit hosts.

The Linux proof rejects failed or non-full change detection and requires all
shards plus the package, independent bundle validation and tooling jobs. It
checks the commit, run, attempt, inventory and completed batches in each
receipt. Shard receipts and synthetic Enhanced Vocabulary failure artifacts
are retained for one day. Strict native capture still needs separate QA evidence.

Swift compiler caching is disabled; the pilot neither restores nor saves CAS
objects and provides no warm-cache evidence. Measure each workflow from creation
through its last job, including queue time, all verification jobs and the
trial's final proof. Record build time, the slowest shard and package duration.
One pilot is not evidence for switching the required workflow or declaring a
performance target met.
