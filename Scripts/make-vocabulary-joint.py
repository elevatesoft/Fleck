#!/usr/bin/env python3
"""Derive the Vocabulary joint from the pinned upstream RNNTJoint.mlmodelc.

usage: make-vocabulary-joint.py UPSTREAM_RNNTJOINT_MLMODELC OUTPUT_DIR

The source is RNNTJoint.mlmodelc from FluidInference/parakeet-tdt-0.6b-v2-coreml at revision
ee09c569f73759e6d44c9bd16766f477b2b36d39 (CC BY 4.0). One line of model.mil changes so that the
"logits" output returns the values before softmax and log. The weights are unchanged.
"""
import hashlib
import pathlib
import shutil
import sys

FILES = ("analytics/coremldata.bin", "coremldata.bin", "model.mil", "weights/weight.bin")
BEFORE = "x = var_31_cast_fp16)[name = tensor<string, []>(\"cast_0\")];"
AFTER = "x = linear_2_cast_fp16)[name = tensor<string, []>(\"cast_0\")];"


def pins():
    lines = (pathlib.Path(__file__).parent / "vocabulary-joint.SHA256SUMS").read_text().splitlines()
    return {line.split()[1].split("/", 2)[2]: line.split()[0] for line in lines}


def main(source, output):
    source = pathlib.Path(source)
    target = pathlib.Path(output) / "RNNTJointLogits.mlmodelc"
    if target.exists():
        sys.exit(f"error: {target} already exists")
    for name in FILES:
        (target / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source / name, target / name)
    model = target / "model.mil"
    text = model.read_text()
    if text.count(BEFORE) != 1:
        sys.exit("error: model.mil is not the pinned upstream joint")
    model.write_text(text.replace(BEFORE, AFTER))
    for name, expected in pins().items():
        if hashlib.sha256((target / name).read_bytes()).hexdigest() != expected:
            sys.exit(f"error: {name} does not match its pin")
    print(target)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
