# Gemma cleanup model terms

- Converted model: [`mlx-community/gemma-3-4b-it-qat-4bit`](https://huggingface.co/mlx-community/gemma-3-4b-it-qat-4bit/tree/3d9ef289111449933c22761961f16a5df237ce2a)
- Immutable revision: `3d9ef289111449933c22761961f16a5df237ce2a`
- Model family: Google DeepMind's [Gemma 3 4B](https://huggingface.co/google/gemma-3-4b-it)
- Conversion: mlx-community, MLX QAT 4-bit. The converter's description points
  to a likely [Google QAT source](https://huggingface.co/google/gemma-3-4b-it-qat-q4_0-unquantized),
  but does not provide authoritative provenance for that exact checkpoint.
- Terms: [Gemma Terms of Use](https://ai.google.dev/gemma/terms)
- Use restrictions: [Gemma Prohibited Use Policy](https://ai.google.dev/gemma/prohibited_use_policy)

Gemma is custom-licensed third-party material and is not covered by Fleck's
MPL-2.0 license. The install flow asks you to **Accept and Download**.
Installing or using the model locally constitutes acceptance of the Gemma
Terms of Use.

The pinned converter card's license and base-model metadata conflict with
the Gemma configuration and its own conversion description. Those fields
are not evidence that Qwen terms apply. The exact model lineage and
applicable terms must be resolved before public enablement.

Model weights are downloaded separately from the pinned upstream repository
and are not tracked or redistributed by Fleck. Fleck does not bundle or mirror
the weights. Direct download is not a determination that this install flow
falls outside the Gemma Terms' definition of Distribution. If the flow
constitutes Distribution, or if Fleck later distributes weights, review the
exact payload and comply with §3.1, including the Agreement, enforceable use
restrictions, required Notice, and prominent markings on modified files, as
applicable.
