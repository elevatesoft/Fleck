# Pinned native license and notice corpus

[`SOURCES.tsv`](SOURCES.tsv) maps each text to its source revision or release
tag and SHA-256. From this directory, run `shasum -a 256 -c SHA256SUMS` to
check the copies, including the existing Sparkle, Lucide, and Feather texts one
directory up. Preserve upstream bytes, including whitespace and line endings.

The corpus covers the license and notice files identified for the ordinary
app and agent, the enhanced app and Gemma helper, and the copied icon
geometry. The scopes record where the dependency was inventoried, not all
binaries that can contain it. The two EventSource pins have identical MIT
text but separate provenance. The MCP Swift SDK's single upstream LICENSE
carries Apache-2.0, MIT and CC BY 4.0 text; the audit found no separate root
NOTICE or per-file MIT header under `Sources/MCP`.

The MLX Swift pin records `Source/Cmlx/mlx` at
`ce45c52505c8158ea48d2a54e8caae05efd86bfe` and `Source/Cmlx/mlx-c` at
`0726ca922fc902c4c61ef9c27d94132be418e945`. The corpus includes their texts
and the nlohmann/json, {fmt}, and metal-cpp license files as vendored by MLX
Swift. Its [vendor notes](https://github.com/ml-explore/mlx-swift/blob/0bb916c67f4b9e5c682cbe02a42c701c93ab5021/Source/Cmlx/vendor-README.md)
identify the versions and the upstream metal-cpp patch. The Sparkle text is
from the upstream source tag; the binary artifact's copy must be checked
at packaging.

Before distributing a full-edition build, verify the final app and helper
link maps, framework and compiled resource provenance, and any additional
vendored notices for the actual payload. The full-edition release packager
stages the applicable texts for the 2.0.0 link graph (the ordinary library
notices, FluidAudio, fastcluster and vbx) in `Contents/Resources/Licenses`
and checks their hashes against the pinned digests. The Gemma cleanup helper
is not part of the 2.0.0 full edition; the MLX and helper texts remain here
for a future build that includes it. Source-only tooling and research
materials are listed separately in
[`THIRD_PARTY_NOTICES.md`](../../../THIRD_PARTY_NOTICES.md).
