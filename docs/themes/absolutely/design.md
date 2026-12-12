# Absolutely

**Status: user-approved design; not implemented or visually verified.** A warm coral-red accent adds a little momentum to the native Fleck workspace while graphite and white keep writing calm. Color marks actions and active state, not a stack of decorative panels.

## Semantic tokens

Opaque sRGB defaults; appearance and override behavior follow the shared [token contract](../README.md).

| Token | Light | Dark |
| --- | --- | --- |
| `window` | `#FFFFFF` | `#191615` |
| `sidebar` | `#F2F4F6` | `#211E1D` |
| `editorOpaque` | `#FFFFFF` | `#1A1716` |
| `card` | `#FFFFFF` | `#221F1E` |
| `raised` | `#FFFFFF` | `#2E2B2A` |
| `border` | `#767C82` | `#868280` |
| `textPrimary` | `#17191C` | `#F9F5F3` |
| `textSecondary` | `#515960` | `#C5C1BF` |
| `selectionFill` | `#E1DDDB` | `#4E4948` |
| `selectionText` | `#17191C` | `#F9F5F3` |
| `accent` | `#A33C2D` | `#FF9B7A` |
| `accentText` | `#FFFFFF` | `#33150E` |
| `hoverFill` | `#E7EAED` | `#2A2624` |
| `focusRing` | `#A33C2D` | `#FF9B7A` |
| `link` | `#A33C2D` | `#FF9B7A` |
| `caption` | `#535B62` | `#B5B1AF` |
| `success` | `#216E3A` | `#77D99B` |
| `warning` | `#825300` | `#FFD166` |
| `error` | `#B42318` | `#FF8580` |
| `capsuleSurface` | `#FFFFFF` | `#242120` |
| `capsuleText` | `#17191C` | `#F9F5F3` |
| `capsuleBorder` | `#767C82` | `#868280` |

## Native application treatment

Use coral for a selected note, link, focus ring, and the single prominent action; keep menu notes, editor chrome, Settings, and Dictionary on their neutral role surfaces. Pinned notes use the same selection pairing as the menu. The capsule can use a restrained coral indicator for a meaningful active state, while agent/MCP status remains green/amber/red semantic feedback rather than an all-coral treatment.

Light, Dark, and System are global modes, not variants of the palette; Appearance offers this palette family and the global mode, but no separate Accent color, Editor text color, or Editor background controls. All native Fleck surfaces use these palette tokens. Previously saved values for those three settings remain intact for lossless compatibility but are dormant and not applied while this named palette is selected. Per-note tab colors remain note-content metadata across palette changes; for a tab using its stored fill, choose selection ink against that actual fill at 4.5:1 or better rather than assuming white or black from the mode. The screenshot shows only a small coral Absolutely swatch; the warm red direction is inferred from that chip, not an official Absolutely token set. Let native Liquid Glass remain functional chrome and keep the editor opaque. On white or black wallpaper, all text stays on token surfaces; Reduce Transparency swaps to the defined opaque surface, and Increase Contrast strengthens borders and focus outlines while retaining text/icons alongside color.

**Evidence limit:** the provided menu crop does not show notes, settings, the capsule, or colors in context. No logo or website asset is changed, and the approved values have not been visually verified in native UI.
