#!/usr/bin/env python3
"""Writes Scripts/filing-model-recipe.json: how to rebuild the pinned filing weights from the publishers' files.

usage: generate-filing-model-recipe.py FILING_MODELS_DIR E5_SAFETENSORS CE_SAFETENSORS
"""
import base64, hashlib, json, struct, sys
from pathlib import Path

SOURCES = [
    ("e5", "intfloat/e5-small-v2", "ffb93f3bd4047442299a41ebb6fa998a38507c52"),
    ("ce", "cross-encoder/ms-marco-MiniLM-L6-v2", "233902d25c440f23af6f7d6e94d2946bac0bee0a"),
]


def assemble(weight, raw):
    header_length = struct.unpack_from("<Q", raw)[0]
    header = json.loads(raw[8 : 8 + header_length])
    tensors = {}
    for name, tensor in header.items():
        if name != "__metadata__":
            start, end = (8 + header_length + offset for offset in tensor["data_offsets"])
            tensors.setdefault(hashlib.sha256(raw[start:end]).digest(), start)
    count = struct.unpack_from("<I", weight)[0]
    position, segments, last = 64, [], 0
    for index in range(count):
        sentinel, _, size, offset = struct.unpack_from("<IIQQ", weight, position)
        assert sentinel == 0xDEADBEEF, f"blob {index} has no header"
        source = tensors.get(hashlib.sha256(weight[offset : offset + size]).digest())
        assert source is not None, f"blob {index} is not a source tensor"
        if offset > last:
            segments.append(base64.b64encode(weight[last:offset]).decode())
        segments.append([source, size])
        last = offset + size
        position = (last + 63) // 64 * 64
    if last < len(weight):
        segments.append(base64.b64encode(weight[last:]).decode())
    rebuilt = b"".join(
        base64.b64decode(part) if isinstance(part, str) else raw[part[0] : part[0] + part[1]] for part in segments
    )
    assert rebuilt == weight
    return segments


def main():
    models, *downloads = map(Path, sys.argv[1:])
    scripts = Path(__file__).resolve().parent
    pins = [line.split() for line in (scripts / "filing-models.SHA256SUMS").read_text().splitlines()]
    recipe = {"sources": [], "files": []}
    raws = {}
    for (model, repository, revision), download in zip(SOURCES, downloads):
        raw = download.read_bytes()
        raws[model] = (len(recipe["sources"]), raw)
        recipe["sources"].append({
            "url": f"https://huggingface.co/{repository}/resolve/{revision}/model.safetensors",
            "bytes": len(raw),
            "sha256": hashlib.sha256(raw).hexdigest(),
        })
    for digest, path in pins:
        path = path.removeprefix("./")
        data = (models / path).read_bytes()
        assert hashlib.sha256(data).hexdigest() == digest, path
        entry = {"path": path, "bytes": len(data), "sha256": digest}
        if path.endswith("weights/weight.bin"):
            source, raw = raws[path.split(".")[0]]
            entry["source"] = source
            entry["segments"] = assemble(data, raw)
        recipe["files"].append(entry)
    (scripts / "filing-model-recipe.json").write_text(json.dumps(recipe, separators=(",", ":")) + "\n")


if __name__ == "__main__":
    main()
