# Dictation speech comparison

Evaluation only. Nothing here is linked into Fleck or changes a model it ships.
The release owner must confirm that 2.0.0 is public before downloads, builds,
audio generation, any model run, or PR publication. No training, old exams,
Voice Arena clips, or hosted ASR. Use a single Mini lease and stage just one
downloaded challenger at a time. Check physical free space against the shared
queue's floor with staging and compiler scratch included. The release goes first.

## 1. Freeze and validate the inputs

`synthetic-v1.json` has 48 freshly written takes: 24 named, 12 unnamed clear-fit
and 12 intended Inbox. It includes shared and confusable titles, title-as-content,
invented saved Vocabulary, number forms, no-pause prefixes, short taps and long
dictations. The `long` tag is script intent, not measured duration. This set is
open and diagnostic, not a release holdout or an estimate for all speakers.

After release, render each `spoken` field once using locally available voices
or a consenting reader. Predeclare voice/pace by case ID, include multiple
voices and actual takes just below and above 35 seconds plus at least two
over 60 seconds, and keep `joined` examples continuous. Verify the recording
against the reference before scoring; do not change it after looking at model
output. Normalize file format once to mono PCM16 WAV at 16 kHz, preserving
speech edges and leading/trailing context. Do not denoise, compress, or cut
each arm differently. Label actual audio lengths from `frames / 16000`.

All paths in this example are operator-provided, outside the repository. Use
restrictive permissions and a non-synced Mini scratch folder.

```sh
umask 077
tool=Tools/DictationSpeechComparison
python3 "$tool/replay.py" stage "$tool/synthetic-v1.json" "$audio_dir" "$new_stage"
frozen="$new_stage/frozen.json"
```

Each input file is named `<case-id>.wav`. `stage` rejects missing, non-PCM, or
truncated audio and freezes file SHA-256, frames, case order and corpus SHA-256.
It also emits a draft release receipt and the input for Fleck's FLEC-513 prepared
Debug replay. Use only the checked WAV copies; after capture, recheck their
identity before attaching the digest to each observation. Do not commit WAV,
scratch notes, raw receipts, benchmark logs, or `.build`/`Package.resolved`.

## 2. Score the actual public 2.0.0 package first

Record the release receipt, variant, tag/commit/tree, bundle version/build,
archive and executable/helper digests, signature, and installed model digests.
Do not substitute Build 567, a source-built app, or a prepared diagnostic for
the package. The prepared Debug replay is gated out of Release and reports
diagnostic milestones, not visible terminal text. It belongs in a separate
diagnostic lane only. For the shipping control verify the actual bundled
Vocabulary joint with `replay.py verify-vocabulary-joint "$release_app"` and
the separately installed Parakeet files with `verify-model parakeet-v2`.
If the public variant does not offer Enhanced Local, record that fact and
score the shipped configuration; don't label that ASR as Parakeet.

Use an isolated synthetic library matching the case manifest. Bind its note
UUIDs to fixture IDs and use a clean snapshot for each take. Enable the listed
synthetic saved words through normal settings; verify the app's chosen
recognizer and security boundary. Use a verified local loopback or physical
playback for the real capture path. Document how audio was fed and timing was
observed. Acoustic replay is not a byte-identical microphone feed; only the
standalone file comparisons below claim identical decoder input files. If safe
isolation, key-up timing, visible terminal text, or persisted placement cannot
be verified, report those measurements as unavailable rather than substituting
Debug timings, save time, a capsule preview, or the first draft. Keep first
launch, cold-first, post-idle and warm receipts separate from each other.

Record one JSONL row per frozen case, using `release-template.jsonl` for IDs
and digests. Set `status` to `saved`, `no_speech`, `crash`, `error`, `timeout`
or `not_run`. Use `writes` for observed **persisted** insertions only, each
`{"note":"fixture-id","body":"inserted text"}`; `note: null` means Inbox. Keep
repeated writes as separate entries. Record any first/transient writes in
`firstWrites` with the same shape. `releaseToFinalMs` is measured from physical
release (or stop) to visible terminal text **later verified persisted**, using
the same monotonic observation clock. Leave unavailable times null. For
no-fix adjudicate `{"textUsable":true,"changedFact":false}` in `adjudication`;
don't mark a paraphrase wrong just for punctuation. Compare the first and final
writes, retain any observed transient changed fact or wrong destination, and
add `lost: true` if evidence confirms loss. In a separate untimed Undo check,
add `undoFailed: true/false` if tested. For a clear two-destination reference
use `expectedWrites` with both stable IDs and their individual body references.
Then no-fix and exact split require each payload once and one correct Undo.
Report incomplete evidence; no observed serious failures is not proof of none.

```sh
python3 "$tool/score.py" app "$tool/synthetic-v1.json" "$frozen" "$release_jsonl"
```

Right-note denominator includes all named or unnamed single-note intents,
respectively; clear-fit Inbox is a miss. Wrong-note denominator is captures
with any actual non-Inbox note write, including transient and false filings.
P50 and p95 use nearest rank over all opportunities, with failures/missing
final counted as deadline misses. A quantile reaching missing values is
reported as unavailable; the top 5% here is only about three observations.

## 3. Compare recognizers on identical files

`model-lock.json` is the exact required runtime payload, not every file in the
upstream repo. Hugging Face files are at `/<repo>/resolve/<revision>/<path>`;
the lock uses SHA-256 for LFS payloads and Git blob SHA-1 (including the `blob`
header) for ordinary files whose upstream API only gives a blob ID. Verify
every file on receipt. Keep original notices/cards outside the staged model
folder. No binaries or upstream license texts are checked into this tool.

| Arm | Files and bytes | Mini source verified without fetching payload |
|---|---:|---|
| Shipped Parakeet TDT v2 | 21 files, 464,413,247 B. Separately, 4 bundled Vocabulary-joint files, 3,459,462 B, pinned by `Scripts/vocabulary-joint.SHA256SUMS`. | Prefer installed copy. [Norton0924 on ModelScope](https://modelscope.cn/models/Norton0924/parakeet-tdt-0.6b-v2-coreml) lists an exact 21/21 size and SHA-256 match at the mirror revision in the lock. Preserve [NVIDIA and FluidInference CC BY 4.0 attribution and Fleck joint change](../../Sources/FleckApp/Resources/ThirdPartyNotices.md). |
| Cohere Transcribe 2.0 Nano | 16 files, 454,448,193 B, `q8` INT8 v3 encoder + v5 INT8 decoder and cross-KV model; optional alignment adds 6 files / 55,495,807 B. | `https://hf-mirror.com` matched all pins; largest-file HEAD 200. [Core ML conversion and Apache-2.0 attribution](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml/tree/e7abe35295a4d6e7cea3d8c81655f7223f10b31f). |
| TranscribePsy2 0.6B | 17 files, 633,818,155 B, verbatim Core ML conversion. | `https://hf-mirror.com` matched all pins; largest-file HEAD 200. Retain [converter notices](https://huggingface.co/Landgrafchik/transcribepsy2-0.6b-coreml/blob/be00a1bf4fd43cc1d06683f3c58bbcca62de0a7b/README.md), [Tether's Apache-2.0 checkpoint attribution](https://huggingface.co/qvac/TranscribePsy2-0.6B/blob/262713ce81f8284619a16847a53c98554b07ee4c/ATTRIBUTIONS.md) and CC BY 4.0 ancestry/graph changes. |
| NVIDIA Nemotron 3.5 streaming 0.6B | 1 GGUF, 741,548,352 B, OpenMDW-1.1; NeMo-Speech.cpp runtime under Apache-2.0 at the separate repo pin. | `https://hf-mirror.com` matched pinned file; HEAD 200. Reject ModelScope `mudler/parakeet-cpp-gguf`: its similarly named Q8 file is 983,696,512 B and is not the same model artifact. Follow the [native spike's provenance](../LocalDictationCandidateAdapters/Spikes/NemotronASR/NeMoSpeech/REVISION.md). |

Use the mirror anonymously; never provide credentials to it. Direct Hugging
Face failed to connect from the Mini. No exact ModelScope match was found for
the three challengers. A HEAD proves reachability, not the bytes; recheck at
run time. If a pinned payload isn't accessible, skip that arm or bring an
independently hash-verified copy of **public model files only** from an
authorized route; don't change precision/runtime to get a convenient mirror.
After `replay.py verify-model "$arm" "$weights"`, run locally with networks
denied. Verify resolved runtime revisions too.

For the three Core ML arms: build this standalone Swift package in the approved
scratch and lock lane, with `FLECK_ASR_ARM` set to `parakeet-v2`, `cohere-nano`,
or `transcribepsy2`. Use a separate scratch/cache/config per arm, the existing
Mini Swift cache protections, and `--disable-keychain` on every Swift call.
The output executable is `fleck-asr-comparison`; pass `frozen.json` and the
verified model folder (`$weights/q8` for Nano; use the exact folder name
`parakeet-tdt-0.6b-v2-coreml` for the shipping arm), then optional `--warmup <case-id>`
for an unscored first decode, or just a case ID for one cold process. This uses an offline local
loader and an isolated process. Nano is English, verbatim, alignment off.
Psy2 uses the `.ultra` loader; confirm vocabulary/front end and compare several
clips against the upstream checkpoint locally before relying on its conversion.
`CoreMLBatch` has not been compiled at prep time. If the runtime can't load a
pin, keep that arm unscored until the problem is resolved; never upgrade the
shipping control to a different FluidAudio version.

For Nemotron, use the existing native evaluator from the pinned local
spike. No `--probe-blocked-decode` in a timed run. The requests drive one
resident model and 160 ms pacing; retain all partial/finish/cadence receipts
locally. Reject gross pacing drift before comparing release-to-final timing;
`feedEndToFinalMs` measures the internal feed end, not hardware key-up.

```sh
python3 "$tool/replay.py" nemotron-requests "$frozen" "$requests"
"$nemotron_evaluator" --model-path "$weights/$gguf" --runtime-path "$runtime" \
  --source-path "$source" < "$requests" > "$events"
python3 "$tool/replay.py" nemotron-import "$frozen" "$events" "$nemotron_receipt"
python3 "$tool/score.py" asr "$tool/synthetic-v1.json" "$frozen" "$nemotron_receipt" \
  --arm nemotron-streaming --control "$parakeet_receipt"
```

Core ML outputs use the same scoring schema, with model arm and pinned model
and runtime revisions on each row. `complete-receipt --arm <arm>` fills absent
rows as `not_run`; confirmed failures should be recorded as such, not dropped.
For readiness, time until models are loaded, first attempt in a new process,
and warmed decoder time separately. For warm timing predeclare a filler or
report the first row separately; don't count it as a warm trial. Use repeated,
balanced orders and a Parakeet rerun between challengers to detect load drift;
the one-download rule prevents retaining multiple challengers simultaneously.
Measure native process peak RSS in bytes (Darwin `time -l` for the standalone
Nemotron session), and report app + helper/system pressure separately; process
RSS does not capture all ANE/driver memory. Compare batch notional release to
decoder final versus streaming actual feed end to decoder final. Neither is
the app's release-to-persisted terminal text.

Aggregate WER uses casefolded Unicode tokens and deterministic edit alignment;
punctuation/case are not word errors. Strict spans and catalog extras are
separate from the declared number alias metrics (`forty two`/`42`, for example).
An ending present but nonterminal is distinguishable from a missing phrase.
The ordinary denominator excludes premarked name, Vocabulary and number words;
unaligned insertions are separate. Compare paired WER with declared numeric aliases;
strict WER separately exposes formatting differences. Paired intervals resample clips using the same
IDs/digests. A clip interval is conditional on this synthetic set, not a
speaker-population confidence interval. Use the open synthetic score for
diagnosis; no winner on a difference inside noise, and no ship decision without
independent data, name/ending/Vocabulary parity, safe filing, and real 8 GB checks.

Do not use Fleck History's `rawTranscript` as pre-Vocabulary ground truth:
the shipping Enhanced renderer can already have applied acoustic swaps.
Keep the offline raw control and matched post-Vocabulary evidence separate.
Use app output versus the documented raw control only after verifying the
input/audio boundary, and do not impute missing evidence. Nano word alignment
is not the Parakeet acoustic check; Psy2 and Nemotron get no such credit
without a separately proven equivalent. Keep any post-Vocabulary parity test
matched to the exact configured Vocabulary and the same cleanup/filing policy.

### Fleck spelling probe

The `f01`–`f12` supplement has three named voice slots, each with two takes
starting a note title with **Fleck** and two saying **Fleck** mid-sentence.
Choose three distinct installed voices before rendering, record which voice
goes in each slot, and reuse the same WAVs in both Vocabulary conditions.
Score the aligned target word by voice and position, separating **Fleck**,
**Flug**, **Fluck**, other, missing, and no transcript. Replay unchanged clips
with and without **Fleck** saved alongside the base saved list. In the ASR
score pass `--fleck-saved` and `--fleck-unsaved` only with observed receipts
for that arm, carrying `fleckVocabulary: "saved"` or `"unsaved"` plus `raw`
and `postVocabulary` from the corresponding boundaries. Use `not_run` rows
for clips outside that probe (`complete-receipt --arm <arm> --fleck-vocabulary
saved` or `unsaved`). The scorer counts spelling transitions, reports raw
drift, and compares saved versus unsaved only on matching normalized raw
transcripts. For a model with no compatible Vocabulary step, report
the step unsupported; don't fabricate a post-Vocabulary observation.

Prior release-owner evidence says today's correction repairs **Fluck** but
not **Flug**. Treat that as a known contrast to check, not a result from this
set. If a spelling never occurs in the raw probe, report no opportunity to
reproduce that repair; any forced-text control is diagnostic and separate.

## 4. Private recording (once provided)

Use the approved 12-prompt sheet as intent, not a verbatim script. Locally cut
the provided master once, retain the clip offsets and digest, exclude verbal
index markers, and lock a human transcript, expected values and routes before
seeing outputs. Keep the master, derived WAVs, reference JSON and all receipts
under Mini-only access; never attach any of them, send text/audio to free
models, or copy phrases into commits or reports. Run the released app lane
first, then each ASR arm. Report aggregate counts and failure classes only.
These takes are diagnostic, not training material or a four-engine ranking.
