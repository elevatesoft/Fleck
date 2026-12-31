import hashlib
import json
import tempfile
import unittest
import wave
from pathlib import Path

import replay
import score


class ComparisonContract(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.fixture = replay.HERE / "synthetic-v1.json"
        self.corpus = replay.read_json(self.fixture)
        self.cases = replay.index(self.corpus["cases"])
        self.wav_hash = "a" * 64

    def wav(self, path, rate=16000):
        with wave.open(str(path), "wb") as output:
            output.setparams((1, 2, rate, 0, "NONE", "not compressed"))
            output.writeframes(b"\0" * 32000)

    def test_references_and_strata(self):
        self.assertEqual(len(self.cases), 48)
        self.assertEqual({r: sum(c["route"] == r for c in self.cases.values())
                          for r in ["named", "unnamed", "inbox"]}, {"named": 24, "unnamed": 12, "inbox": 12})
        rows = {i: {"status": "ok", "raw": c["spoken"]} for i, c in self.cases.items()}
        report, _ = score.asr(self.corpus, self.cases, rows)
        self.assertEqual(report["raw"]["wer"], 0)
        for bucket in score.BUCKETS:
            self.assertGreater(report["raw"][bucket + "Expected"], 0)
            self.assertEqual(report["raw"][bucket + "Expected"], report["raw"][bucket + "Exact"])
        self.assertEqual(report["postVocabulary"]["cases"], 0)

    def test_spans_ending_and_numbers_do_not_hide_errors(self):
        key = "s01"
        cases = {key: self.cases[key]}
        report, _ = score.asr(self.corpus, cases, {key: {
            "status": "ok", "raw": "Glasshouse Schedule we need 7", "postVocabulary": self.cases[key]["spoken"]}})
        raw = report["raw"]
        self.assertGreater(raw["wer"], 0)
        self.assertEqual(raw["noteExtraCatalog"], 1)
        self.assertEqual(raw["endingPresent"], 0)
        self.assertEqual(raw["numberExact"], 0)
        self.assertEqual(raw["numberExactWithDeclaredAliases"], 1)
        self.assertEqual(report["postVocabulary"]["wer"], 0)
        report, _ = score.asr(self.corpus, cases, {key: {"status": "empty"}})
        self.assertEqual(report["raw"]["deletions"], report["raw"]["words"])
        self.assertEqual(report["status"], {"empty": 1})

    def test_app_counts_transient_wrong_notes_and_failed_latency(self):
        case_ids = ["s01", "s19", "s31", "s32"]
        cases = {key: self.cases[key] for key in case_ids}
        good = lambda key: {"note": cases[key]["note"], "body": cases[key]["body"]}
        report = score.app(cases, {
            "s01": {"status": "saved", "writes": [good("s01")], "releaseToFinalMs": 600,
                    "adjudication": {"textUsable": True, "changedFact": False}},
            "s19": {"status": "saved", "firstWrites": [{"note": "kite-fair", "body": "x"}],
                    "writes": [good("s19")], "releaseToFinalMs": 1700},
            "s31": {"status": "no_speech"},
            "s32": {"status": "saved", "writes": [good("s32")], "releaseToFinalMs": 650},
        })
        self.assertEqual((report["namedRight"], report["unnamedRight"], report["wrongNote"]), (1, 0, 1))
        self.assertEqual((report["actuallyFiled"], report["noFix"], report["noFixUnknown"]), (2, 1, 1))
        self.assertEqual(report["seriousFailures"], 1)
        self.assertEqual(report["releaseToFinalMs"]["p50"], 650)
        self.assertIsNone(report["releaseToFinalMs"]["p95"])
        self.assertEqual(report["releaseToFinalMs"]["withinDeadline"], 2)

    def test_split_needs_undo(self):
        case = dict(self.cases["s01"])
        case["expectedWrites"] = [{"note": "room-8", "body": "Set down the pot."},
                                  {"note": "room-9", "body": "Clean the roller."}]
        row = {"status": "saved", "writes": case["expectedWrites"],
               "adjudication": {"textUsable": True, "changedFact": False, "undoFailed": True}}
        outcome = score.app({"s01": case}, {"s01": row})
        self.assertEqual((outcome["exactSplitWithUndo"], outcome["seriousFailures"]), (0, 1))
        row["adjudication"]["undoFailed"] = False
        self.assertEqual(score.app({"s01": case}, {"s01": row})["exactSplitWithUndo"], 1)

    def test_pair_direction_and_determinism(self):
        base = {"s01": {"words": 5, "errors": 3}, "s02": {"words": 8, "errors": 2}}
        next_ = {"s01": {"words": 5, "errors": 1}, "s02": {"words": 8, "errors": 2}}
        pair = score.paired(base, next_, "errors")
        self.assertEqual(pair, score.paired(base, next_, "errors"))
        self.assertEqual(pair["candidateMinusControlWER"], -2 / 13)
        self.assertEqual(pair["betterClips"], 1)

    def test_digit_formats_do_not_improve_or_hurt_paired_word_accuracy(self):
        key = "s05"
        cases = {key: self.cases[key]}
        _, word = score.asr(self.corpus, cases, {key: {"status": "ok", "raw": cases[key]["spoken"]}})
        report, digit = score.asr(self.corpus, cases, {key: {"status": "ok", "raw": "For Room 8 rinse the clay bucket."}})
        self.assertEqual(report["raw"]["noteExtraCatalog"], 0)
        self.assertEqual(report["raw"]["werWithDeclaredAliases"], 0)
        self.assertEqual(score.paired(word, digit)["candidateMinusControlWER"], 0)
        self.assertGreater(score.paired(word, digit, "errors")["candidateMinusControlWER"], 0)
        wrong, _ = score.asr(self.corpus, cases, {key: {"status": "ok", "raw": "For Room nine rinse the clay bucket."}})
        self.assertEqual(wrong["raw"]["noteExtraCatalog"], 1)

    def test_fleck_probe_keeps_spelling_and_vocabulary_modes_separate(self):
        cases = {k: c for k, c in self.cases.items() if "fleckProbe" in c}
        self.assertEqual(len(cases), 12)
        rows = {k: {"status": "ok", "raw": c["spoken"]} for k, c in cases.items()}
        rows["f01"]["raw"] = rows["f01"]["raw"].replace("Fleck", "Flug")
        rows["f03"]["raw"] = rows["f03"]["raw"].replace("Fleck", "Fluck")
        saved = {k: {**r, "postVocabulary": r["raw"]} for k, r in rows.items()}
        saved["f03"]["postVocabulary"] = cases["f03"]["spoken"]
        report = score.fleck_probe(cases, rows, {"saved": saved, "unsaved": rows})
        self.assertEqual(report["all"]["raw"], {"cases": 12, "fleck": 10, "flug": 1, "fluck": 1})
        self.assertEqual(report["voice-a/note-start"]["vocabulary"]["saved"]["flugToFlug"], 1)
        self.assertEqual(report["mid-sentence"]["vocabulary"]["saved"]["fluckToFleck"], 1)
        self.assertEqual(report["all"]["vocabulary"]["unsaved"]["missingRawOrPost"], 12)
        self.assertEqual(report["all"]["pairedVocabulary"]["missingRawOrPost"], 12)
        unsaved = {k: {**r, "postVocabulary": r["raw"]} for k, r in rows.items()}
        unsaved["f01"]["raw"] = cases["f01"]["spoken"]
        report = score.fleck_probe(cases, rows, {"saved": saved, "unsaved": unsaved})
        paired = report["all"]["pairedVocabulary"]
        self.assertEqual((paired["matchedRaw"], paired["rawTargetDiffers"]), (11, 1))
        self.assertEqual((paired["fluckToFleckSaved"], paired["fluckToFleckUnsaved"]), (1, 0))

    def test_freeze_and_recheck_pcm(self):
        corpus = self.root / "fixture.json"
        corpus.write_text(json.dumps({"cases": [{"id": "tap"}]}))
        source = self.root / "tap.wav"
        out = self.root / "stage"
        self.wav(source, 8000)
        with self.assertRaises(ValueError):
            replay.stage(corpus, self.root, out)
        self.wav(source)
        replay.stage(corpus, self.root, out)
        frozen = out / "frozen.json"
        self.assertEqual(replay.frozen_clips(frozen)["tap"]["wavSHA256"], replay.digest(source))
        requests = self.root / "request.jsonl"
        replay.requests(frozen, requests)
        self.assertEqual([r["operation"] for r in replay.read_lines(requests)], ["load", "transcribe", "shutdown"])
        self.assertEqual(replay.read_json(out / "prepared.json")["takes"][0]["audio"], "tap.wav")
        target = out / "tap.wav"
        target.chmod(0o600)
        target.write_bytes(target.read_bytes()[:-2])
        with self.assertRaises(ValueError):
            replay.requests(frozen, self.root / "bad.jsonl")

    def test_adapter_receipts_and_unattempted_rows(self):
        frozen = self.root / "frozen.json"
        frozen.write_text(json.dumps({"schema": 1, "clips": [
            {"id": key, "wavSHA256": self.wav_hash} for key in ["tap", "lost", "unattempted"]]}))
        events, output = self.root / "events.jsonl", self.root / "receipt.jsonl"
        pinned = replay.read_json(replay.HERE / "model-lock.json")["models"]["nemotron-streaming"]["revision"]
        replay.emit([
            {"schemaVersion": 1, "requestID": "load", "event": "ready", "modelRevision": pinned,
             "runtimeVersion": "nemo-speech-asr 1.0.0"},
            {"schemaVersion": 1, "requestID": "take-tap", "event": "measurement",
             "name": "feedEndToFinalMs", "value": 4, "unit": "ms"},
            {"schemaVersion": 1, "requestID": "take-tap", "event": "final", "transcript": "Buy marbles."},
            {"schemaVersion": 1, "requestID": "take-lost", "event": "partial", "transcript": "Buy"},
        ], events)
        cl = replay.frozen_clips(frozen)
        replay.import_nemotron(frozen, events, output)
        rows = score.check_rows(cl, output, "nemotron-streaming")
        self.assertEqual(rows["tap"]["releaseToFinalMs"], 4)
        self.assertEqual(rows["lost"]["status"], "error")
        self.assertEqual(rows["unattempted"]["status"], "not_run")
        with self.assertRaises(ValueError):
            score.check_rows(cl, output, "cohere-nano")
        with self.assertRaises(ValueError):
            score.check_rows(cl, output, "nemotron-streaming", "saved")
        with self.assertRaises(ValueError):
            score.check_rows({**cl, "tap": {"wavSHA256": "b" * 64}}, output)
        missing = self.root / "missing.jsonl"
        replay.emit(list(rows.values())[:-1], missing)
        with self.assertRaises(ValueError):
            score.check_rows(cl, missing)
        completed = self.root / "completed.jsonl"
        replay.complete(frozen, missing, completed, "nemotron-streaming")
        self.assertEqual(score.check_rows(cl, completed, "nemotron-streaming")["unattempted"]["status"], "not_run")
        empty, saved = self.root / "empty.jsonl", self.root / "saved.jsonl"
        empty.touch()
        replay.complete(frozen, empty, saved, "nemotron-streaming", "saved")
        self.assertEqual(score.check_rows(cl, saved, "nemotron-streaming", "saved")["tap"]["status"], "not_run")

    def test_model_manifest_totals_and_digest_types(self):
        lock = replay.read_json(replay.HERE / "model-lock.json")["models"]
        for arm in ("cohere-nano", "transcribepsy2", "nemotron-streaming"):
            model = lock[arm]
            self.assertEqual(sum(x["bytes"] for x in model["files"]), model["bytes"])
            for file in model["files"]:
                if "sha256" in file:
                    self.assertRegex(file["sha256"], r"^[a-f0-9]{64}$")
                else:
                    self.assertRegex(file["gitBlobSha1"], r"^[a-f0-9]{40}$")
        extra = lock["cohere-nano"]["optionalAlignment"]
        self.assertEqual(sum(x["bytes"] for x in extra["files"]), extra["bytes"])
        data = self.root / "text"
        data.write_bytes(b"synthetic")
        self.assertEqual(replay.digest(data, "sha1", b"blob 9\0"), hashlib.sha1(b"blob 9\0synthetic").hexdigest())


if __name__ == "__main__":
    unittest.main()
