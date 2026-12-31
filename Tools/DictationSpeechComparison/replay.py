"""Stage frozen WAVs and translate the existing local adapter protocol."""

import argparse
import hashlib
import json
import math
import re
import shutil
import wave
from pathlib import Path, PurePosixPath


HERE = Path(__file__).resolve().parent


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def read_lines(path):
    with path.open(encoding="utf-8") as source:
        for line in source:
            if line.strip():
                row = json.loads(line)
                if not isinstance(row, dict):
                    raise ValueError("JSONL rows must be objects")
                yield row


def emit(rows, destination):
    with destination.open("x", encoding="utf-8") as output:
        for row in rows:
            print(json.dumps(row, ensure_ascii=False, allow_nan=False), file=output)


def index(rows):
    result = {}
    for row in rows:
        key = row.get("id")
        if not isinstance(key, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]{0,63}", key) or key in result:
            raise ValueError("invalid or duplicate case ID")
        result[key] = row
    return result


def digest(path, algorithm="sha256", prefix=b""):
    h = hashlib.new(algorithm)
    h.update(prefix)
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def clip(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError("expected a WAV file, not a symlink")
    with wave.open(str(path), "rb") as audio:
        frames = audio.getnframes()
        if ((audio.getnchannels(), audio.getsampwidth(), audio.getframerate(), audio.getcomptype())
                != (1, 2, 16000, "NONE") or not 8000 <= frames <= 2400000):
            raise ValueError("expected mono PCM16/16 kHz, 0.5–150 seconds")
        if len(audio.readframes(frames)) != 2 * frames:
            raise ValueError("incomplete PCM")
    return {"wavSHA256": digest(path), "frames": frames}


def stage(corpus, audio_dir, out):
    cases = index(read_json(corpus)["cases"])
    if not cases:
        raise ValueError("empty corpus")
    inventory = {key: clip(audio_dir / f"{key}.wav") for key in cases}
    out.mkdir(mode=0o700, parents=False, exist_ok=False)
    for key, identity in inventory.items():
        target = out / f"{key}.wav"
        shutil.copyfile(audio_dir / target.name, target)
        if clip(target) != identity:
            raise ValueError("input WAV changed during staging")
        target.chmod(0o400)
    frozen = {"schema": 1, "corpusSHA256": digest(corpus),
              "clips": [{"id": key, **value} for key, value in inventory.items()]}
    (out / "frozen.json").write_text(json.dumps(frozen, indent=2) + "\n")
    (out / "prepared.json").write_text(json.dumps(
        {"schema": 1, "takes": [{"id": key, "audio": f"{key}.wav", "pauseAfter": False} for key in cases]}
    ) + "\n")
    emit(({"id": key, "wavSHA256": value["wavSHA256"], "status": "not_run"}
          for key, value in inventory.items()), out / "release-template.jsonl")


def frozen_clips(path):
    data = read_json(path)
    if data["schema"] != 1:
        raise ValueError("unsupported freeze schema")
    return index(data["clips"])


def model_identity(arm):
    pin = read_json(HERE / "model-lock.json")["models"][arm]
    return {"arm": arm, "modelRevision": pin["revision"], "runtimeRevision": pin["runtimeRevision"]}


def requests(frozen, output):
    clips = frozen_clips(frozen)
    verified = []
    for key, identity in clips.items():
        path = frozen.resolve().parent / f"{key}.wav"
        if clip(path) != {k: identity[k] for k in ("wavSHA256", "frames")}:
            raise ValueError("frozen WAV changed")
        verified.append({"schemaVersion": 1, "requestID": f"take-{key}", "operation": "transcribe",
                         "audioPath": str(path), "sampleRate": 16000, "localeIdentifier": "en"})
    emit([{"schemaVersion": 1, "requestID": "load", "operation": "load"}, *verified,
          {"schemaVersion": 1, "requestID": "shutdown", "operation": "shutdown"}], output)


def import_nemotron(frozen, events, output):
    clips = frozen_clips(frozen)
    identity = model_identity("nemotron-streaming")
    rows = {f"take-{key}": {**identity, "id": key, "wavSHA256": item["wavSHA256"], "status": "not_run"}
            for key, item in clips.items()}
    ready = False
    rejected = False
    closed = False
    observed = set()
    metrics = {"feedEndToFinalMs": "releaseToFinalMs", "requestToFirstPartialMs": "firstPartialMs",
               "feedCadenceMs": "feedCadenceMs"}
    for event in read_lines(events):
        key, kind = event["requestID"], event["event"]
        if event["schemaVersion"] != 1 or closed:
            raise ValueError("unexpected protocol event")
        if key == "load" and kind == "ready" and not ready:
            if (rejected or event.get("modelRevision") != identity["modelRevision"]
                    or event.get("runtimeVersion") != "nemo-speech-asr 1.0.0"):
                raise ValueError("Nemotron load does not match the lock")
            ready = True
        elif key == "shutdown" and kind == "unloaded" and (ready or rejected):
            closed = True
        elif key in rows and ready and rows[key]["status"] == "not_run":
            row = rows[key]
            observed.add(key)
            if kind == "final" and isinstance(event.get("transcript"), str):
                row.update(status="ok" if event["transcript"].strip() else "empty", raw=event["transcript"])
            elif kind in {"failure", "cancelled"}:
                row["status"] = "error"
            elif kind == "measurement" and event["name"] in metrics:
                field, value = metrics[event["name"]], event["value"]
                if (field in row or type(value) not in (int, float) or not math.isfinite(value)
                        or value < 0 or event["unit"] != "ms"):
                    raise ValueError("invalid adapter measurement")
                row[field] = value
            elif kind not in {"partial", "measurement"}:
                raise ValueError("unexpected take event")
        elif key == "load" and kind == "failure" and not ready:
            rejected = True
        elif rejected and key in rows and kind == "failure" and event.get("code") == "not-loaded":
            continue
        else:
            raise ValueError("unexpected request ID or event order")
    for key, row in rows.items():
        if row["status"] == "not_run" and key in observed:
            row["status"] = "error"
        if row["status"] != "ok":
            row.pop("releaseToFinalMs", None)
    emit(rows.values(), output)


def complete(frozen, partial, output, arm, fleck_vocabulary=None):
    clips = frozen_clips(frozen)
    rows = index(read_lines(partial))
    model = model_identity(arm)
    if fleck_vocabulary:
        model["fleckVocabulary"] = fleck_vocabulary
    if any(k not in clips or v.get("wavSHA256") != clips[k]["wavSHA256"] for k, v in rows.items()):
        raise ValueError("partial receipt disagrees with freeze")
    if any(any(row.get(field) != value for field, value in model.items()) for row in rows.values()):
        raise ValueError("partial receipt disagrees with arm")
    emit((rows.get(key, {**model, "id": key, "wavSHA256": identity["wavSHA256"], "status": "not_run"})
          for key, identity in clips.items()), output)


def verify_model(name, root, alignment):
    model = read_json(HERE / "model-lock.json")["models"][name]
    if name == "parakeet-v2":
        manifest = read_json(HERE.parent.parent / model["releaseManifest"])
        if (manifest["modelID"], manifest["revision"], manifest["totalByteCount"]) != (
                model["repository"], model["revision"], model["bytes"]):
            raise ValueError("shipping voice manifest differs from the comparison pin")
        files = [{**entry, "bytes": entry["byteCount"]} for entry in manifest["files"]]
    else:
        files = model["files"]
    expected = model["bytes"]
    if alignment:
        extra = model["optionalAlignment"]
        files = files + extra["files"]
        expected += extra["bytes"]
    if sum(f["bytes"] for f in files) != expected:
        raise ValueError("model lock has inconsistent byte counts")
    for f in files:
        path = PurePosixPath(f["path"])
        if path.is_absolute() or ".." in path.parts:
            raise ValueError("invalid pinned path")
        target = root.joinpath(*path.parts)
        if target.is_symlink() or not target.resolve().is_relative_to(root.resolve()) or not target.is_file():
            raise ValueError(f"missing or unsafe file: {path}")
        if target.stat().st_size != f["bytes"]:
            raise ValueError(f"byte count differs: {path}")
        if "sha256" in f:
            actual, wanted = digest(target), f["sha256"]
        else:
            actual = digest(target, "sha1", f'blob {f["bytes"]}\0'.encode("ascii"))
            wanted = f["gitBlobSha1"]
        if actual != wanted:
            raise ValueError(f"checksum differs: {path}")
    print(json.dumps({"model": name, "revision": model["revision"], "files": len(files), "bytes": expected}))


def verify_vocabulary_joint(app):
    lock = read_json(HERE / "model-lock.json")["models"]["parakeet-v2"]["bundledVocabularyJoint"]
    hashes = HERE.parent.parent / lock["sha256sums"]
    root = app / lock["path"]
    total = 0
    for line in hashes.read_text().splitlines():
        checksum, path = line.split()
        target = root / path
        if not target.resolve().is_relative_to(root.resolve()) or target.is_symlink() or digest(target) != checksum:
            raise ValueError("bundled Vocabulary joint does not match release source")
        total += target.stat().st_size
    if total != lock["bytes"]:
        raise ValueError("bundled Vocabulary joint byte count differs")
    print(json.dumps({"bundledVocabularyJointBytes": total}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    actions = {
        "stage": (stage, ["corpus", "audio_dir", "out"]),
        "nemotron-requests": (requests, ["frozen", "output"]),
        "nemotron-import": (import_nemotron, ["frozen", "events", "output"]),
        "verify-vocabulary-joint": (verify_vocabulary_joint, ["app"]),
    }
    for name, (_, arguments) in actions.items():
        command = sub.add_parser(name)
        for argument in arguments:
            command.add_argument(argument, type=Path)
    verify = sub.add_parser("verify-model")
    verify.add_argument("name", choices=read_json(HERE / "model-lock.json")["models"])
    verify.add_argument("root", type=Path)
    verify.add_argument("--alignment", action="store_true")
    completion = sub.add_parser("complete-receipt")
    for argument in ("frozen", "partial", "output"):
        completion.add_argument(argument, type=Path)
    completion.add_argument("--arm", choices=read_json(HERE / "model-lock.json")["models"], required=True)
    completion.add_argument("--fleck-vocabulary", choices=("saved", "unsaved"))
    options = vars(parser.parse_args())
    action = options.pop("action")
    try:
        handlers = {**{k: v[0] for k, v in actions.items()}, "verify-model": verify_model,
                    "complete-receipt": complete}
        handlers[action](**options)
    except (OSError, ValueError, KeyError, EOFError, wave.Error) as err:
        parser.exit(2, f"{err}\n")


if __name__ == "__main__":
    main()
