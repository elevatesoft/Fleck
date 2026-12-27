# Third-party notices for Fleck app candidates

This bundled summary separates the ordinary application graph from optional
enhanced-model components. It does not relicense third-party material under
Fleck's MPL-2.0 license and does not replace verbatim license or NOTICE files
required for binary distribution. The repository-level inventory is
`THIRD_PARTY_NOTICES.md`.

## Ordinary application and `fleck-agent`

`fleck-agent` links the Model Context Protocol Swift SDK's `MCP` library,
which uses Swift System, SwiftLog, and EventSource. At the ordinary
EventSource pin, `NIOCore` is required even without the optional AsyncHTTPClient
trait. SwiftNIO's dependency graph includes Swift Atomics, Swift Collections and
Swift System. See `THIRD_PARTY_NOTICES.md` for pins and verbatim notice
locations. A final distribution must verify what is linked and embedded.

| Component | Pin | Terms and pinned evidence |
| --- | --- | --- |
| Model Context Protocol Swift SDK | `a0ae212ebf6eab5f754c3129608bc5557637e605` | Apache-2.0, unrelicensed MIT contributions, and CC BY 4.0 documentation, by file. [LICENSE](https://github.com/modelcontextprotocol/swift-sdk/blob/a0ae212ebf6eab5f754c3129608bc5557637e605/LICENSE), SHA-256 `0382b0057770ca05e9c350a50aa3b1c1fea84da0bc81d723bf00b9aa841be58a`. Copyright 2024-2025 Model Context Protocol a Series of LF Projects, LLC. |
| EventSource | `a3a85a85214caf642abaa96ae664e4c772a59f6e` (`1.4.1`) | MIT. [LICENSE](https://github.com/mattt/EventSource/blob/a3a85a85214caf642abaa96ae664e4c772a59f6e/LICENSE.md), SHA-256 `2f9b695627d569a3ce452b2c03fdd34310df78c8ea94edfafd9ce38381e5b502`. Copyright 2025 Mattt. |
| SwiftLog | `a878e7f8f46cfc0e1125e565b5c08e7d5272dc9a` (`1.14.0`) | Apache-2.0. [LICENSE](https://github.com/apple/swift-log/blob/a878e7f8f46cfc0e1125e565b5c08e7d5272dc9a/LICENSE.txt), SHA-256 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`; [NOTICE](https://github.com/apple/swift-log/blob/a878e7f8f46cfc0e1125e565b5c08e7d5272dc9a/NOTICE.txt), SHA-256 `879b241d49b407215a0ad8e1c6a71c358d7b29591b090cf379d37a5f50cff918`. Copyright 2018, 2019 The SwiftLog Project. |
| Swift System | `50688cacbd41d547e9eb9f7a213542340b7c442b` (`1.7.5`) | Apache-2.0 with Runtime Library Exception. [LICENSE](https://github.com/apple/swift-system/blob/50688cacbd41d547e9eb9f7a213542340b7c442b/LICENSE.txt), SHA-256 `2245a990b635558be210fb3eb4f8a6f7a49aebc0fefbf5859146a65ddc7ddcf3`. |
| SwiftNIO | `0b18836bd8b0162e7e17a995a3fbee20ed8f3b2b` (`2.101.3`) | Apache-2.0. [LICENSE](https://github.com/apple/swift-nio/blob/0b18836bd8b0162e7e17a995a3fbee20ed8f3b2b/LICENSE.txt), SHA-256 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`; [NOTICE](https://github.com/apple/swift-nio/blob/0b18836bd8b0162e7e17a995a3fbee20ed8f3b2b/NOTICE.txt), SHA-256 `d25ed2452b3476c342082d11e4e8bf5459174d2836124f842b499850bcebc50e`. |
| Swift Atomics | `0442cb5a3f98ab802acb777929fdb446bda11a34` (`1.3.1`) | Apache-2.0 with Runtime Library Exception. [LICENSE](https://github.com/apple/swift-atomics/blob/0442cb5a3f98ab802acb777929fdb446bda11a34/LICENSE.txt), SHA-256 `770af8291f708538d8ff885a0bbc4e045cd700531741c4f99528d435c14d7f55`. |
| Swift Collections | `a0cb0954ecb21e4e31b0070e6ed5674e8556685a` (`1.6.0`) | Apache-2.0 with Runtime Library Exception. [LICENSE](https://github.com/apple/swift-collections/blob/a0cb0954ecb21e4e31b0070e6ed5674e8556685a/LICENSE.txt), SHA-256 `770af8291f708538d8ff885a0bbc4e045cd700531741c4f99528d435c14d7f55`. |

## Enhanced local candidate

The enhanced route is compile-gated. FluidAudio is pinned at
[`19600a485baa4998812e4654b70d2bab8f2c9949`](https://github.com/FluidInference/FluidAudio/commit/19600a485baa4998812e4654b70d2bab8f2c9949)
and is Apache-2.0. Its pinned [LICENSE](https://github.com/FluidInference/FluidAudio/blob/19600a485baa4998812e4654b70d2bab8f2c9949/LICENSE)
has SHA-256
`c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4`.
FluidAudio also carries third-party terms for fastcluster (Daniel Müllner and
Google, BSD 2-Clause-style) and vbx (Apache-2.0).


## Parakeet TDT 0.6B V2 Core ML model

The Enhanced Local model is
[`FluidInference/parakeet-tdt-0.6b-v2-coreml`](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml/tree/ee09c569f73759e6d44c9bd16766f477b2b36d39)
at immutable revision
`ee09c569f73759e6d44c9bd16766f477b2b36d39`. Its pinned
[model card](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml/blob/ee09c569f73759e6d44c9bd16766f477b2b36d39/README.md)
credits NVIDIA for the
[`Parakeet TDT 0.6B v2` base model](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2)
and the FluidInference team for the Core ML conversion and Swift integration.
The conversion is the upstream modification. Builds with the Vocabulary audio
check also include one Fleck-modified file, described below; other builds do not
distribute a Fleck-modified model. The converted card and NVIDIA's card
declare [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
See the [license text](https://creativecommons.org/licenses/by/4.0/legalcode).
The converted card refers to a `LICENSE` file that is absent at this pin.

The model is not MPL-covered. The install flow downloads separately from the
pinned upstream repository. Apart from the joint file below, Fleck does not
bundle, mirror or redistribute the weights. Builds with content filing include the license text as
`Contents/Resources/Licenses/CC-BY-4.0-legalcode.txt`. The model is provided
without warranties; see Section 5 of the license. NVIDIA and FluidInference do
not endorse Fleck.

### Vocabulary audio check

Builds with this check include `RNNTJointLogits.mlmodelc` in
`Contents/Resources/VocabularyJoint`. It is `RNNTJoint.mlmodelc` from the pinned
repository above. Changed by Fleck: in `model.mil`, the `logits` output now
returns the values before softmax and log. The weights are unchanged. It remains
under CC BY 4.0, with the license text in
`Contents/Resources/Licenses/CC-BY-4.0-legalcode.txt`, and is provided without
warranties. NVIDIA and FluidInference do not endorse Fleck.

## Content filing models

Builds with content filing download the original weight files of the two models
below from their publishers' Hugging Face repositories, at the revisions named
here, and assemble Core ML conversions of them on this Mac. The model graphs
those conversions use are in `Contents/Resources/FilingModelSource`. License
texts are in `Contents/Resources/Licenses`. Fleck changed their
file format and graph. Neither model is covered by Fleck's MPL-2.0 license, and
their authors do not endorse Fleck.

### E5-small-v2 (text embedding)

- Source: https://huggingface.co/intfloat/e5-small-v2, revision
  ffb93f3bd4047442299a41ebb6fa998a38507c52
- Authors: Liang Wang, Nan Yang, Xiaolong Huang, Binxing Jiao, Linjun Yang,
  Daxin Jiang, Rangan Majumder, Furu Wei. "Text Embeddings by Weakly-Supervised
  Contrastive Pre-training", arXiv:2212.03533.
- Initialized from MiniLM (https://huggingface.co/microsoft/MiniLM-L12-H384-uncased).
- License: MIT. Copyright (c) Microsoft Corporation. Full text:
  LICENSE-MIT-microsoft-unilm.txt
- Changes by Fleck: converted to a compiled Core ML model (macOS 14 ML Program);
  attention computed one head at a time; token ids and segment flags packed into
  one input; position ids and padding mask built inside the model; mean pooling
  and normalization built in. Weights keep their original 32-bit float values.
  The unused BERT pooler layer and the position_ids buffer are dropped.

### ms-marco-MiniLM-L6-v2 (cross-encoder)

- Source: https://huggingface.co/cross-encoder/ms-marco-MiniLM-L6-v2, revision
  233902d25c440f23af6f7d6e94d2946bac0bee0a
- From the Sentence Transformers cross-encoder project, based on
  cross-encoder/ms-marco-MiniLM-L12-v2, itself based on Microsoft's
  MiniLM-L12-H384-uncased (MIT, Copyright (c) Microsoft Corporation).
- License: Apache-2.0. Full text: LICENSE-Apache-2.0.txt
- Changes by Fleck: converted to a compiled Core ML model (macOS 14 ML Program);
  attention computed one head at a time; token ids and segment flags packed into
  one input; position ids and padding mask built inside the model. Weights keep
  their original 32-bit float values. The position_ids buffer is dropped.

Sentence Transformers library notice (also `sentence-transformers-NOTICE.txt`;
the model repository has no NOTICE of its own, so it is reproduced as a
courtesy):

    Sentence Transformers
    Copyright 2019-2025
    Ubiquitous Knowledge Processing (UKP) Lab
    Technische Universität Darmstadt
    Copyright 2025-present
    Hugging Face, Inc.

### Training data

Both models were trained in part on Microsoft's MS MARCO dataset, whose terms
describe it as intended for non-commercial research purposes
(https://microsoft.github.io/msmarco/Notice.html). Fleck does not include or
distribute the dataset. The models are used under the licenses their publishers
state above.

### Tokenizer vocabulary (vocab.txt)

- The BERT base uncased vocabulary, unchanged
  (https://huggingface.co/google-bert/bert-base-uncased;
  https://github.com/google-research/bert).
- License: Apache-2.0. Full text: LICENSE-Apache-2.0.txt

## Distribution status

The current packaging paths do not yet include the complete verbatim
license/NOTICE corpus for the ordinary or enhanced link graphs. Do not treat
this summary alone as binary-distribution clearance.
