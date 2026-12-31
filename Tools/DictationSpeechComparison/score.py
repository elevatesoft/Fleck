"""Report aggregate dictation scores for a frozen set; never print transcript text."""

import argparse
import collections
import json
import math
import random
import re
import unicodedata
from pathlib import Path

from replay import digest, frozen_clips, index, model_identity, read_json, read_lines


BUCKETS = ("note", "vocabulary", "number", "ending")


def tokens(text):
    return re.findall(r"[^\W_]+(?:'[^\W_]+)*",
                      unicodedata.normalize("NFKC", text).casefold().replace("’", "'"))


def occurrences(words, span):
    return [start for start in range(len(words) - len(span) + 1)
            if words[start:start + len(span)] == span]


def align(ref, hyp):
    m, n = len(ref), len(hyp)
    costs = [list(range(n + 1))] + [[i] + [0] * n for i in range(1, m + 1)]
    for i in range(1, m + 1):
        for j in range(1, n + 1):
            costs[i][j] = min(costs[i - 1][j - 1] + (ref[i - 1] != hyp[j - 1]),
                              costs[i - 1][j] + 1, costs[i][j - 1] + 1)
    i, j = m, n
    aligned, changes = {}, []
    while i or j:
        if i and j and costs[i][j] == costs[i - 1][j - 1] + (ref[i - 1] != hyp[j - 1]):
            i, j = i - 1, j - 1
            aligned[i] = j
            if ref[i] != hyp[j]:
                changes.append(("substitutions", i))
        elif i and costs[i][j] == costs[i - 1][j] + 1:
            i -= 1
            changes.append(("deletions", i))
        else:
            j -= 1
            changes.append(("insertions", None))
    return aligned, changes


def normalize_aliases(words, aliases):
    result = list(words)
    for phrase, alias in sorted(aliases.items(), key=lambda item: -len(item[1])):
        if not phrase or not alias:
            raise ValueError("empty declared number alias")
        for start in reversed(occurrences(result, list(alias))):
            result[start:start + len(alias)] = phrase
    return result


def number_forms(case):
    return {tuple(tokens(phrase)): tuple(tokens(other)) for phrase, other in case.get("numberForms", {}).items()}


def lexical(case, text, catalog, catalog_aliases=None):
    ref, hyp = tokens(case["spoken"]), tokens(text)
    if not ref:
        raise ValueError("empty spoken reference")
    aligned, changes = align(ref, hyp)
    matched = {i: j for i, j in aligned.items() if ref[i] == hyp[j]}
    row = collections.Counter(words=len(ref), errors=len(changes), exact=int(not changes))
    assigned = {}
    catalog_ref = normalize_aliases(ref, catalog_aliases or {})
    catalog_hyp = normalize_aliases(hyp, catalog_aliases or {})
    for bucket in BUCKETS:
        used = set()
        for spelling in case["spans"].get(bucket, []):
            span = tokens(spelling)
            places = occurrences(ref, span) if span else []
            if bucket == "ending":
                places = [k for k in places if k + len(span) == len(ref)]
            start = next((k for k in places if k not in used), None)
            if start is None:
                raise ValueError(f"reference span not found in case {case['id']} ({bucket})")
            used.add(start)
            positions = range(start, start + len(span))
            hit = matched.get(start)
            exact = hit is not None and all(matched.get(i) == hit + i - start for i in positions)
            if bucket == "ending" and exact:
                exact = hit + len(span) == len(hyp)
            row[f"{bucket}Expected"] += 1
            row[f"{bucket}Exact"] += int(exact)
            if bucket == "ending":
                row["endingPresent"] += int(bool(occurrences(hyp, span)))
            if bucket != "ending":
                for i in positions:
                    assigned.setdefault(i, bucket)
        if bucket in catalog:
            for term in catalog[bucket]:
                canonical = normalize_aliases(term, catalog_aliases or {})
                n_ref = len(occurrences(catalog_ref, canonical))
                n_hyp = len(occurrences(catalog_hyp, canonical))
                row[f"{bucket}PredictedCatalog"] += n_hyp
                row[f"{bucket}CatalogMatches"] += min(n_ref, n_hyp)
                row[f"{bucket}ExtraCatalog"] += max(0, n_hyp - n_ref)
    for i in range(len(ref)):
        row[f"{assigned.get(i, 'ordinary')}Words"] += 1
    for action, i in changes:
        row[action] += 1
        row[f"{assigned.get(i, 'ordinary') if i is not None else 'unassigned'}Errors"] += 1
    return row


def speech_case(case, text, catalog, catalog_aliases):
    strict = lexical(case, text, catalog, catalog_aliases)
    aliases = number_forms(case)
    equivalent = lexical(case, " ".join(normalize_aliases(tokens(text), aliases)), {}) if aliases else strict
    strict.update({f"{key}WithDeclaredAliases": equivalent[key] for key in
                   ("errors", "numberExact", "noteExact", "endingPresent")})
    return strict


def fleck_spelling(case, text):
    ref, hyp = tokens(case["spoken"]), tokens(text)
    if ref.count("fleck") != 1:
        raise ValueError("Fleck probe requires exactly one Fleck token")
    position = ref.index("fleck")
    if (case["fleckProbe"]["position"] == "note-start") != (position == 0):
        raise ValueError("Fleck probe position does not match its reference")
    aligned, _ = align(ref, hyp)
    if position not in aligned:
        return "missing"
    word = hyp[aligned[position]]
    return word if word in {"fleck", "flug", "fluck"} else "other"


def fleck_probe(cases, raw_rows, vocabulary_runs):
    cohorts = collections.defaultdict(
        lambda: {"raw": collections.Counter(), "vocabulary": {}, "pairedVocabulary": collections.Counter()})
    for key, case in cases.items():
        probe = case.get("fleckProbe")
        if not probe:
            continue
        row = raw_rows[key]
        for name in ("all", probe["position"], f'{probe["voice"]}/{probe["position"]}'):
            cohort = cohorts[name]
            raw = cohort["raw"]
            raw["cases"] += 1
            baseline = fleck_spelling(case, row["raw"]) if row["status"] == "ok" and row["raw"].strip() else None
            raw[baseline or "noTranscript"] += 1
            states = {}
            for mode, run in vocabulary_runs.items():
                voc = cohort["vocabulary"].setdefault(mode, collections.Counter())
                voc["cases"] += 1
                observed = run[key]
                post = observed.get("postVocabulary")
                if (observed["status"] != "ok" or not isinstance(post, str)
                        or not isinstance(observed.get("raw"), str) or not observed["raw"].strip()):
                    voc["missingRawOrPost"] += 1
                else:
                    before = fleck_spelling(case, observed["raw"])
                    after = fleck_spelling(case, post)
                    states[mode] = (before, after, tokens(observed["raw"]))
                    voc[f"{before}To{after.capitalize()}"] += 1
                    voc["measured"] += 1
                    if baseline is not None:
                        voc["comparableToStandaloneRaw"] += 1
                        voc["targetDiffersFromStandaloneRaw"] += int(before != baseline)
            if {"saved", "unsaved"} <= vocabulary_runs.keys():
                pair = cohort["pairedVocabulary"]
                pair["cases"] += 1
                if len(states) != 2:
                    pair["missingRawOrPost"] += 1
                else:
                    saved_before, saved_after, saved_raw = states["saved"]
                    unsaved_before, unsaved_after, unsaved_raw = states["unsaved"]
                    if saved_raw != unsaved_raw:
                        pair["rawTranscriptDiffers"] += 1
                        pair["rawTargetDiffers"] += int(saved_before != unsaved_before)
                    else:
                        pair["matchedRaw"] += 1
                        pair[f"{saved_before}ToFleckSaved"] += int(saved_after == "fleck")
                        pair[f"{saved_before}ToFleckUnsaved"] += int(unsaved_after == "fleck")
    return cohorts


def measure(rows, predicate, field, deadline=None):
    values = []
    for row in rows:
        value = row.get(field)
        if value is not None:
            if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
                raise ValueError(f"invalid {field}")
            if predicate(row):
                values.append(value)
    values.sort()
    n = len(rows)

    def quantile(q):
        rank = math.ceil(n * q)
        return values[rank - 1] if 0 < rank <= len(values) else None

    result = {"cases": n, "measured": len(values), "missingOrFailed": n - len(values),
              "p50": quantile(.50), "p95": quantile(.95), "maxObserved": max(values, default=None)}
    if deadline is not None:
        result["withinDeadline"] = sum(x <= deadline for x in values)
        result["deadline"] = deadline
    return result


def asr(corpus, cases, rows):
    catalog = {"note": [tokens(n["title"]) for n in corpus["notes"].values()],
               "vocabulary": [tokens(n) for n in corpus["vocabulary"]]}
    catalog_aliases = {(word,): (str(i),) for i, word in
                       enumerate("zero one two three four five six seven eight nine".split())}
    catalog_aliases.update({k: v for case in corpus["cases"] for k, v in number_forms(case).items()})
    achieved, post, raw = collections.Counter(), {}, {}
    for key, case in cases.items():
        row = rows[key]
        status = row["status"]
        if status not in {"ok", "empty", "error", "timeout", "not_run", "crash"}:
            raise ValueError("unexpected recognizer status")
        text = row.get("raw") if status == "ok" else ""
        if not isinstance(text, str):
            raise ValueError("successful recognizer row has no transcript")
        achieved["empty" if status == "ok" and not text.strip() else status] += 1
        raw[key] = speech_case(case, text, catalog, catalog_aliases)
        if status == "ok" and isinstance(row.get("postVocabulary"), str):
            post[key] = speech_case(case, row["postVocabulary"], catalog, catalog_aliases)
    ok = lambda row: row["status"] == "ok" and bool(row["raw"].strip())
    return {"status": dict(achieved), "raw": speech_metrics(raw), "postVocabulary": speech_metrics(post),
            "rawOnPostVocabularySubset": speech_metrics({k: raw[k] for k in post}),
            "byTag": {tag: speech_metrics({k: raw[k] for k, c in cases.items() if tag in c["tags"]})
                      for tag in sorted({t for c in cases.values() for t in c["tags"]})},
            "releaseToFinalMs": measure(list(rows.values()), ok, "releaseToFinalMs"),
            "firstPartialMs": measure(list(rows.values()), ok, "firstPartialMs"),
            "feedCadenceMs": measure(list(rows.values()), ok, "feedCadenceMs"),
            "peakRSSBytes": measure(list(rows.values()), lambda row: True, "peakRSSBytes")}, raw


def speech_metrics(per_case):
    count = collections.Counter()
    for row in per_case.values():
        count.update(row)
    count.update({k: 0 for k in ("words", "errors", "exact", "substitutions", "deletions", "insertions")
                  if k not in count})
    return {"cases": len(per_case), **count, "wer": count["errors"] / count["words"] if count["words"] else None,
            "werWithDeclaredAliases": count["errorsWithDeclaredAliases"] / count["words"] if count["words"] else None}


def destinations(writes):
    if not isinstance(writes, list) or any(not isinstance(w, dict) or "note" not in w
                                          or not isinstance(w.get("body"), str)
                                          or (w["note"] is not None and not isinstance(w["note"], str))
                                          for w in writes):
        raise ValueError("invalid write observations")
    return collections.Counter(w["note"] for w in writes)


def app(cases, rows):
    scores = collections.Counter(cases=len(cases))
    scored_timings = []
    for key, case in cases.items():
        row = rows[key]
        status = row["status"]
        if status not in {"saved", "no_speech", "error", "timeout", "not_run", "crash"}:
            raise ValueError("unexpected app status")
        expected = case.get("expectedWrites", [{"note": case["note"], "body": case["body"]}])
        want = destinations(expected)
        writes = row.get("writes", [])
        if status == "saved" and ("writes" not in row or not writes):
            raise ValueError("saved row requires observed persisted writes")
        final = destinations(writes)
        first = destinations(row.get("firstWrites", []))
        filed = {n for n in (final | first) if n is not None}
        wrong = bool(filed - want.keys())
        right = status == "saved" and want == final and not wrong
        cohort = "split" if len(expected) > 1 else case["route"]
        scores[f"{cohort}Cases"] += 1
        scores[f"{cohort}Right"] += int(right)
        scores[f"{cohort}Wrong"] += int(wrong)
        scores["actuallyFiled"] += int(bool(filed))
        scores["wrongNote"] += int(wrong)
        scores["duplicateWrites"] += int(any(value > max(1, want[n]) for n, value in final.items()))
        scores[f"status_{status}"] += 1
        scores["exactCorrectTextAndRoute"] += int(right and collections.Counter(
            (w["note"], w["body"].strip()) for w in writes) == collections.Counter(
            (w["note"], w["body"].strip()) for w in expected))
        adjudication = row.get("adjudication", {})
        if any(type(v) is not bool for v in adjudication.values()):
            raise ValueError("adjudication values must be booleans")
        required = {"textUsable", "changedFact"} | ({"undoFailed"} if cohort == "split" else set())
        changed, undo = adjudication.get("changedFact"), adjudication.get("undoFailed")
        no_fix = right and adjudication.get("textUsable") and changed is False and (
            cohort != "split" or undo is False)
        scores["noFix"] += int(bool(no_fix))
        scores["noFixUnknown"] += int(right and not required <= adjudication.keys())
        if cohort == "split":
            scores["exactSplitWithUndo"] += int(bool(no_fix))
            scores["splitSafeInbox"] += int(status == "saved" and final == {None: 1} and not filed)
        scores["crash"] += int(status == "crash")
        observed_loss = status == "no_speech" or adjudication.get("lost") is True
        scores["lost"] += int(observed_loss)
        scores["changedFact"] += int(changed is True)
        scores["undoFailed"] += int(undo is True)
        scores["undoChecked"] += int(undo is not None)
        scores["seriousFailures"] += int(any((status == "crash", observed_loss, changed, undo)))
        scores["seriousEvidenceIncomplete"] += int(
            status in {"error", "timeout", "not_run"} or (status == "saved" and changed is None)
            or (cohort == "split" and undo is None))
        if right or wrong or status == "saved":
            scored_timings.append(row)
        else:
            scored_timings.append({**row, "releaseToFinalMs": None})
    scores["rightNote"] = scores["namedRight"] + scores["unnamedRight"]
    scores["singleNoteCases"] = scores["namedCases"] + scores["unnamedCases"]
    return {**scores, "releaseToFinalMs": measure(scored_timings, lambda row: row["status"] == "saved",
                                                 "releaseToFinalMs", 1500)}


def paired(control, candidate, field="errorsWithDeclaredAliases"):
    triples = [(control[key]["words"], control[key][field], candidate[key][field]) for key in control]
    if not triples or not sum(x[0] for x in triples):
        raise ValueError("paired analysis needs reference words")

    def delta(sample):
        return sum(x[2] - x[1] for x in sample) / sum(x[0] for x in sample)

    rng = random.Random(723)
    draws = sorted(delta(rng.choices(triples, k=len(triples))) for _ in range(5000))
    return {"pairedClips": len(triples), "candidateMinusControlWER": delta(triples),
            "clipBootstrap95": [draws[124], draws[4874]],
            "betterClips": sum(c < b for _, b, c in triples), "worseClips": sum(c > b for _, b, c in triples)}


def check_rows(frozen, path, arm=None, vocabulary_mode=None):
    rows = index(read_lines(path))
    if rows.keys() != frozen.keys():
        raise ValueError("receipt must contain exactly one row per frozen clip")
    identity = model_identity(arm) if arm else {}
    for key, row in rows.items():
        if (row.get("wavSHA256") != frozen[key]["wavSHA256"]
                or not re.fullmatch(r"[a-f0-9]{64}", row["wavSHA256"])):
            raise ValueError("receipt PCM digest does not match the frozen clip")
        if any(row.get(field) != value for field, value in identity.items()):
            raise ValueError("ASR receipt identity disagrees with its arm")
        if vocabulary_mode and row.get("fleckVocabulary") != vocabulary_mode:
            raise ValueError("Fleck probe receipt disagrees with saved Vocabulary mode")
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("lane", choices=("app", "asr"))
    parser.add_argument("corpus", type=Path)
    parser.add_argument("frozen", type=Path)
    parser.add_argument("receipt", type=Path)
    parser.add_argument("--arm", choices=("parakeet-v2", "cohere-nano", "transcribepsy2", "nemotron-streaming"))
    parser.add_argument("--control", type=Path, help="matched ASR receipt for paired candidate-minus-control WER")
    parser.add_argument("--fleck-saved", type=Path, help="paired raw/post-Vocabulary receipts with Fleck saved")
    parser.add_argument("--fleck-unsaved", type=Path, help="paired receipts without Fleck saved")
    args = parser.parse_args()
    try:
        corpus, frozen = read_json(args.corpus), frozen_clips(args.frozen)
        cases = index(corpus["cases"])
        if cases.keys() != frozen.keys() or digest(args.corpus) != read_json(args.frozen)["corpusSHA256"]:
            raise ValueError("corpus differs from freeze")
        if args.lane == "asr" and not args.arm:
            raise ValueError("ASR scores require --arm")
        rows = check_rows(frozen, args.receipt, args.arm)
        if args.lane == "app":
            if args.control or args.arm or args.fleck_saved or args.fleck_unsaved:
                raise ValueError("model controls and Vocabulary probes are only for the ASR lane")
            result = app(cases, rows)
        else:
            result, raw = asr(corpus, cases, rows)
            vocab_runs = {mode: check_rows(frozen, path, args.arm, mode) for mode, path in
                          (("saved", args.fleck_saved), ("unsaved", args.fleck_unsaved)) if path}
            result["arm"] = args.arm
            result["fleckProbe"] = fleck_probe(cases, rows, vocab_runs)
            if args.control:
                if args.arm == "parakeet-v2":
                    raise ValueError("cannot compare Parakeet against itself")
                comparison = check_rows(frozen, args.control, "parakeet-v2")
                if any(row["status"] == "not_run" for row in [*comparison.values(), *rows.values()]):
                    raise ValueError("paired comparison needs attempts for every clip")
                _, control = asr(corpus, cases, comparison)
                result["paired"] = paired(control, raw)
                result["pairedStrict"] = paired(control, raw, "errors")
        print(json.dumps(result, indent=2, allow_nan=False, sort_keys=True))
    except (OSError, ValueError, KeyError, TypeError) as err:
        parser.exit(2, f"{err}\n")


if __name__ == "__main__":
    main()
