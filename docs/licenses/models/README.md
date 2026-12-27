# Model terms references

These texts were collected on 2026-12-20. `shasum -a 256 -c SHA256SUMS` checks
the retained copies. These are reference instruments, not LICENSE files from
the pinned model repositories or proof of redistribution rights.

| Copy | Source |
| --- | --- |
| [CC BY 4.0 legal code](CC-BY-4.0-legalcode.txt) | [Creative Commons plain text](https://creativecommons.org/licenses/by/4.0/legalcode.txt) |
| [Gemma Terms of Use](Gemma-Terms-of-Use.txt) | [Google's Markdown text](https://gemma.ai/resources/terms.md.txt), last modified April 1, 2026 |
| [Gemma Prohibited Use Policy](Gemma-Prohibited-Use-Policy.txt) | [Google's Markdown text](https://gemma.ai/resources/prohibited-use.md.txt), last modified February 21, 2024 |

Both install flows download directly from their pinned upstream repositories;
Fleck does not bundle or mirror those weights. The 2.0.0 full edition bundles
only the filing model graphs (E5-small-v2, ms-marco-MiniLM-L6-v2), `vocab.txt`
and `recipe.json` in `Contents/Resources/FilingModelSource`; the weights download
from their publishers; their texts are in `filing/`. The audit
checked path and declared size for every manifest entry. For LFS entries it
compared the declared upstream SHA-256, **not the downloaded payload bytes**.

| Offering | Immutable revision | Manifest entries | Independently byte-hashed | LFS declarations matched |
| --- | --- | ---: | ---: | ---: |
| FluidInference Parakeet TDT 0.6B v2 Core ML | `ee09c569f73759e6d44c9bd16766f477b2b36d39` | 21 | 9 | 12 |
| mlx-community Gemma 3 1B QAT 4-bit (public source manifest) | `15fed4eafb456c6fcb2a1165f19ac609670ed14b` | 10 | — | — |
| mlx-community Gemma 3 4B QAT 4-bit (reference candidate) | `3d9ef289111449933c22761961f16a5df237ce2a` | 14 | 11 | 3 |

The 1B QAT row records the public source manifest pin; its files were checked
for presence and length, not byte-hashed.

**Parakeet.** The converter and NVIDIA cards declare CC BY 4.0. The
converter's pinned card names NVIDIA's base model and credits FluidInference
for the Core ML conversion and Swift integration. It references a `LICENSE`
file that is missing at the pin. CC BY 4.0 §3(a) asks for creator credit, the
license or its link, and a change statement; it does not depend on the
converter having committed a LICENSE file. The legal code is included here and
the attribution block is in `ThirdPartyNotices.md`. Keep the attribution and
modification statement with any distributed copy.

**Gemma.** The public source manifest pins
`mlx-community/gemma-3-1b-it-qat-4bit` at
`15fed4eafb456c6fcb2a1165f19ac609670ed14b`; the 4B QAT pin above is a
reference candidate. Google's terms list Gemma 3, but the 4B converter card
declares a Qwen license and an InternVL base model. Those fields contradict
the Gemma configuration and the converter's own description. The likely
Google QAT model card is access-gated and its contents were not verified.
The Gemma cleanup model is not offered or downloaded by the 2.0.0 full
edition. Resolve the lineage and terms with authoritative evidence for the
pin or select and review a different immutable artifact before any future
enablement.

**MS MARCO.** Both filing models were trained with MS MARCO data. Microsoft's
page says the datasets are intended for non-commercial research purposes and
does not say whether trained weights inherit that restriction; the MIT and
Apache-2.0 labels come from the model publishers and do not settle it. That
training-data question remains open for the two filing models.

Separately, review whether the in-app direct download and acceptance flow
satisfy the applicable model terms. For Gemma, if the flow is Distribution
under §3.1, the Agreement and enforceable use restrictions must accompany
the distribution as specified, modified files need prominent markings, and
non-hosted distribution requires a text Notice with the wording below.
The Gemma terms do not grant rights to Google's marks. This review does not
authorize use of third-party marks or future mirroring or bundling.

> Gemma is provided under and subject to the Gemma Terms of Use found at gemma.ai/resources/terms
