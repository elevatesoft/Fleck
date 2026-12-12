# Capy

Light uses paper white and gray. Dark uses graphite. Capy's public blue marks actions and interaction rather than filling the surrounding chrome.

## Semantic tokens

Opaque sRGB defaults; appearance and override behavior follow the shared [token contract](../README.md).

| Token | Light | Dark |
| --- | --- | --- |
| `window` | `#FFFFFF` | `#181818` |
| `sidebar` | `#F4F4F4` | `#222222` |
| `editorOpaque` | `#FFFFFF` | `#191919` |
| `card` | `#FFFFFF` | `#242424` |
| `raised` | `#FFFFFF` | `#2E2E2E` |
| `border` | `#767676` | `#909090` |
| `textPrimary` | `#191919` | `#F2F2F2` |
| `textSecondary` | `#555555` | `#C0C0C0` |
| `selectionFill` | `#E4EAFC` | `#29324B` |
| `selectionText` | `#191919` | `#F2F2F2` |
| `accent` | `#3B5DE8` | `#456AF6` |
| `accentText` | `#FFFFFF` | `#FFFFFF` |
| `hoverFill` | `#EAEAEA` | `#2D2D2D` |
| `focusRing` | `#3B5DE8` | `#7699FB` |
| `link` | `#2A44AF` | `#7699FB` |
| `caption` | `#575757` | `#B0B0B0` |
| `success` | `#216E3A` | `#77D99B` |
| `warning` | `#825300` | `#FFD166` |
| `error` | `#B42318` | `#FF8580` |
| `capsuleSurface` | `#FFFFFF` | `#262626` |
| `capsuleText` | `#191919` | `#F2F2F2` |
| `capsuleBorder` | `#767676` | `#909090` |

## Native application treatment

Let blue identify selection, links, keyboard focus, and genuinely primary actions; keep menu-bar notes and pinned editor chrome neutral so long text remains the focus. Settings and Dictionary use the same semantic roles, while capsule and agent/MCP surfaces use the shared paired accent and explicit status colors.

Light, Dark, and System remain independent global appearance modes; Appearance offers this palette family and the global mode, but no separate Accent color, Editor text color, or Editor background controls. Previously saved values for those three settings remain intact for lossless compatibility but are dormant while this named palette is selected. Per-note tab colors remain note-content metadata; choose ink against a stored fill at 4.5:1 or better rather than assuming white or black from the mode. The public [Capy site](https://capy.ai/) and [Capy Docs](https://docs.capy.ai/) use `#3B5DE8` and `#456AF6` as Light and Dark primary fills; Fleck uses the public brand's darker and lighter blue steps for links and uses its own achromatic surface ramp. Keep the editor opaque. Reduce Transparency maps glass to the matching opaque role, and Increase Contrast makes token borders and focus edges explicit.
