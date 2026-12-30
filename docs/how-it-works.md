# How Fleck works

A technical tour of the source: how the package is put together, what happens
to an edit, and how dictation and the Agent Connector stay inside their
limits. For the short version, see the [README](../README.md). For the system
boundaries, see [Architecture](../ARCHITECTURE.md).

This page describes Fleck 2.0.0. The release build supports downloadable voice,
filing and wording models. A plain source build uses the Apple Speech-only
graph described [below](#the-release-build-and-its-models).

## Three everyday flows

Each flow ends in the same place: a single state owner (`AppState`) that
applies the change and saves it.

1. **Write.** Click the menu-bar icon (or open the pinned window) and type. The
   editor is a real macOS text view with native selection, input methods,
   spelling, and VoiceOver support. Undo and Redo act on the open note's
   editor history, not the window's history. Edits go to `AppState`, which
   hands them to `LocalStore` to save.
2. **Dictate.** Hold the talk key in any app, or click the microphone in a note.
   Speech becomes text on the Mac. With the cursor in a Fleck note, the text
   goes there. Otherwise Fleck files it in the note it belongs to, or in Inbox.
3. **Connect an agent (optional).** Create a profile, grant it capabilities,
   and share specific notes or a confirmed folder. A local MCP client talks to
   the `fleck-agent` helper, which talks to the app over a private socket.
   Every write names the revision it expects, so it cannot silently overwrite
   newer work. Changes show up in Activity, with Undo for eligible edits.

## Package structure

```mermaid
flowchart TB
  subgraph exes["Executables"]
    App["Fleck<br/>FleckApp"]
    Bridge["fleck-agent<br/>FleckAgentBridge"]
    Eval["fleck-model-eval<br/>FleckModelEvaluator"]
    Lab["fleck-capture-lab<br/>FleckCaptureLab"]
  end

  subgraph libs["Libraries"]
    Protocol["FleckAgentProtocol<br/>versioned IPC types and framing"]
    Evaluation["FleckModelEvaluation<br/>deterministic evaluation records"]
    Core["FleckCore<br/>models, persistence, recovery,<br/>agent policy and mutation engines"]
    EventHTTP["CFleckEventHTTP<br/>outbound callback transport"]
  end

  MCP[("MCP Swift SDK<br/>pinned revision")]
  Sparkle[("Sparkle<br/>pinned update framework")]
  Enhanced[("Enhanced candidate package<br/>release build (2.0.0)")]

  App --> Core
  App --> Protocol
  App --> EventHTTP
  App --> Sparkle
  Bridge --> Core
  Bridge --> Protocol
  Bridge --> MCP
  Protocol --> Core
  Evaluation --> Core
  Eval --> Evaluation
  Lab --> Core
  App -. "FLECK_ENHANCED_CANDIDATE=1 (release build)" .-> Enhanced
```

`FleckCore` has no UI dependency, and `FleckAgentProtocol` depends only on core value types. The app and the bridge never import each other: they meet across the protocol. See [the package manifest](../Package.swift) for the full graph and [the lockfile](../Package.resolved) for exact dependency pins.

| Target | Responsibility |
| --- | --- |
| `FleckCore` | Note and workspace models, mutations, Markdown operations, search and backlinks, preferences, persistence and recovery, import/export, personal dictionary, dictation history, and agent policy, mutation, undo, and activity engines. |
| `FleckAgentProtocol` | Versioned request and response types, endpoint conventions, and framed local IPC. |
| `FleckApp` | macOS lifecycle, menu-bar and pinned-window scenes, AppKit editor, onboarding, settings, dictation, and the in-app agent service. |
| `FleckAgentBridge` | The separately packaged `fleck-agent` MCP/CLI process: private credential lookup, argument validation, and the Unix-socket client. |
| `CFleckEventHTTP` | Outbound transport for approved agent event callbacks. |
| `FleckModelEvaluation` / `FleckModelEvaluator` | Deterministic evaluation records and a command-line evaluator (`fleck-model-eval`) for local-model candidates. |
| `FleckCaptureLab` | Developer tooling (`fleck-capture-lab`) for controlled visual capture. Not part of the core note path. |

## Runtime composition

```mermaid
flowchart TB
  subgraph shell["Fleck app (FleckApp)"]
    Scenes["MenuBarExtra, pinned window, Settings"]
    State["AppState<br/>owns the live workspace"]
    Editor["Native editor<br/>NSTextView"]
    Dict["Dictation runtime"]
    IPC["Agent IPC server<br/>capability authority"]
  end

  Store[("LocalStore<br/>Application Support")]
  Speech["On-device speech: Apple or Parakeet<br/>and optional cleanup"]
  Client["Local MCP client or CLI"]
  Bridge["fleck-agent"]

  Scenes --> State
  Editor <--> State
  Dict --> State
  IPC --> State
  State --> Store
  Dict --> Speech
  Client --> Bridge
  Bridge -- "private same-user Unix socket" --> IPC
```

`AppState` is the single owner of the live workspace. It coordinates saves, recovery, Trash, import/export, search, file references, and agent mutations, so every change, whether it came from you, from dictation, or from an agent, follows the same path and is visible the same way. SwiftUI presents the shell; the editor wraps a real `NSTextView` so the macOS text system keeps doing the hard parts.

## Storage and recovery

```mermaid
flowchart LR
  Change["Edit, dictation, or agent mutation"] --> State["AppState<br/>debounced ordinary saves"]
  State --> Store["LocalStore<br/>serialized access"]
  Store --> Atomic["Atomic replacement"]
  Atomic --> Files[("Markdown bodies, RTF sidecars,<br/>JSON workspace and preferences")]
  Store --> Snap[("Previous-generation snapshot")]
```

Fleck stores readable Markdown note bodies, optional RTF sidecars, and JSON workspace and preference data under your Application Support directory. `AppState` debounces ordinary saves. `LocalStore` serializes access, writes with atomic replacement, and keeps a previous-generation snapshot for recovery. This makes the data inspectable and crash-tolerant. **It is not encryption**: software already running as your macOS user can operate within your user's authority. Agent Connector secrets are in separate, owner-only files, never in note files or preferences.

See the [storage boundary](../ARCHITECTURE.md#storage-boundary) for more detail.

## Images

Inline image import accepts image **file URLs**, such as files copied or dragged
from Finder, and PNG or TIFF images pasted from other apps.
Fleck copies valid images of up to 100 MiB and 100 million pixels into its local
image library, keeps the imported original bytes across editor undo and redo,
and initially fits the displayed image proportionally to the available
editor width with a 320-point height cap. The editor also supports resizing
and rotating inline images. Notes, RTF state, exports, and agent
text retain absolute local-file Markdown references, so image content is not a
portable or self-contained export.

Copying a selection that mixes text and images puts real image data on the
clipboard: rich HTML with embedded PNG images, an RTFD flavor with in-memory
attachments, and sanitized plain and RTF fallbacks that describe images instead
of exposing local file paths. Pasting that content back into Fleck restores the
managed images and formatting through a private pasteboard payload.

## Dictation pipeline

```mermaid
flowchart TB
  Trigger["Talk key in any app<br/>or the note's microphone"] --> Speech["Speech to text on this Mac<br/>Parakeet or Apple Speech"]
  Speech --> Vocab["Vocabulary and<br/>rule-based cleanup"]
  Vocab --> Where{"Cursor in a<br/>Fleck note?"}
  Where -- "yes" --> Insert["Insert at the cursor"]
  Where -- "no" --> Filing{"Does it clearly<br/>belong to a note?"}
  Filing -- "yes" --> Note["Save to that note"]
  Filing -- "not sure" --> Inbox["Save to Inbox"]
  Insert --> Improve["Improve wording, if on<br/>rewords the saved text"]
  Note --> Improve
  Inbox --> Improve
```

- **Speech.** Fleck uses NVIDIA Parakeet TDT 0.6B v2 once you download it, and
  Apple Speech otherwise. On macOS 26 or later the Apple path uses
  `SpeechAnalyzer` with `DictationTranscriber`; earlier versions use
  `SFSpeechRecognizer` in on-device mode. None of them sends audio to a cloud
  recognizer.
- **Vocabulary.** Fleck uses the spellings you add to Vocabulary when it hears
  a match, even if it sounds like an ordinary word. Fleck is more cautious
  with spellings it suggests. It can leave matches unchanged in quotes, code,
  or existing note titles.
- **Saved first, reworded after.** The rule-based text is saved right away. If
  **Improve wording** is on and its model is ready, the model then rewords that
  saved text. It has a time limit, and its answer is checked against what was
  heard. If it is late, rejected or unavailable, the saved text stays. If the
  dictation is too long for the model, Fleck can still remove standalone
  hesitations such as ‘um’ and ‘uh’ when the rules can do so safely.
- **Filing.** With the filing models installed, start with a note's name to
  help Fleck file the rest there. You don't have to pause after the name, even
  in a long dictation. If Fleck files the text using that opening as a filing
  instruction, it can leave the name out of the saved text. Two small Core ML
  models compare what you said with your notes on your Mac. If the match isn't
  clear, the words stay in Inbox.
- **Audio.** Recordings aren't kept once they're text. A recording that doesn't get transcribed is saved on your Mac, even if you quit Fleck or have history turned off. It stays until Fleck transcribes it or you delete it in Dictation History. History keeps text and outcomes for 30 days.

The [dictation boundary](../ARCHITECTURE.md#dictation-boundary) describes the
capture modes. Use synthetic content for
[native dictation testing](../TESTING.md#dictation).

## Agent Connector

The local connector is prepared automatically, but **no agent can access a
note until you explicitly grant access**. A profile can receive four
capabilities, plus explicit note grants or an explicitly confirmed folder
grant that may include future notes in that folder. To manage exclusions
across all profiles or stop an event subscription, use **Settings → General →
Agent privacy**. See the [agent workspace boundary](../ARCHITECTURE.md#agent-workspace-boundary)
for the local authorization rules.

```mermaid
sequenceDiagram
  participant Client as MCP client or CLI
  participant Bridge as fleck-agent
  participant App as Fleck app (capability authority)
  participant Store as AppState and LocalStore

  Client->>Bridge: Tool call, for example replace_lines
  Bridge->>Bridge: Load private credential, validate arguments
  Bridge->>App: Framed request over private AF_UNIX socket
  App->>App: Same-user peer check, profile capability and note grant check
  alt Unknown, private, or not granted
    App-->>Bridge: Same safe absence response for all three
  else Granted
    App->>Store: Apply only if the expected revision still matches
    Store-->>App: New revision and visible activity record
    App-->>Bridge: Result
  end
  Bridge-->>Client: Result
```

The bridge exposes a static registry of **13 MCP note and activity tools**. The list is filtered by the profile's current capabilities. The app also checks the target's note or folder grant on each call.

| Capability | Tools |
| --- | --- |
| `notes.list` | `list_shared_notes` |
| `notes.read` | `read_note`, `list_tasks`, `list_agent_activity` |
| `notes.write` | `append_text`, `insert_text`, `replace_lines`, `delete_lines`, `add_task`, `rename_task`, `set_task_state`, `remove_task` |
| `changes.undo` | `undo_agent_change` |

Safety properties built into the protocol:

- **No blind overwrites.** Every write carries the revision it expects and a caller-owned operation ID, so stale writes do not clobber newer work and a retried write does not duplicate. Line replacement and deletion also carry a SHA-256 of the lines the caller observed.
- **Bounded input.** Text arguments are capped at 65,536 UTF-8 bytes, and tool schemas reject unknown properties.
- **No enumeration.** Unknown, private, and unauthorized targets return the same safe absence response, so error messages cannot be used to discover which notes exist.
- **Visible and reversible.** Activity returns through the same state owner as every other change, and eligible changes can be undone.
- **Local request path.** A private `AF_UNIX` socket with same-user peer checks; credentials live in owner-only files. The note request path has no inbound HTTP listener.

> **Trust boundary.** This is a cooperative local-client boundary. It limits accidental or over-broad access by clients you configured; it cannot defend against malicious software already running as your macOS user or control a connected client's use of an online service.

Public `main` also contains opt-in note and task event subscriptions. Observation is off by default. Outbound, signed callbacks require scoped owner consent and a verified HTTPS endpoint. See the [changelog](../CHANGELOG.md).

## The release build and its models

The 2.0.0 release build includes the local Enhanced graph: **NVIDIA Parakeet TDT
0.6B v2** (Core ML) for local transcription and the bundled **E5-small-v2** and
**ms-marco-MiniLM-L6-v2** Core ML models for on-device content filing. Parakeet
is optional. It is downloaded separately from its pinned upstream repository (CC BY 4.0; see
[`ThirdPartyNotices.md`](../Sources/FleckApp/Resources/ThirdPartyNotices.md)). The
filing model graphs, vocabulary and `recipe.json` are in
`Contents/Resources/FilingModelSource`; the two weight files download from
their pinned Hugging Face revisions like the voice model, and their license
texts are in `Contents/Resources/Licenses`; they are not MPL-covered. The release
build also ships a cleanup helper and adapter; the base model,
`mlx-community/Qwen3-1.7B-4bit` (Apache-2.0), downloads at a pinned revision
with the voice model and is not MPL-covered either. The Gemma cleanup
model is not offered or downloaded in 2.0.0; its notice and manifest remain in
the source for a future enablement. The Apple Speech-only edition keeps the
Enhanced graph out.

| | Apple Speech-only build | Release build (2.0.0) |
| --- | --- | --- |
| Dependencies | The pinned [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) and Sparkle, with resolutions in [`Package.resolved`](../Package.resolved) | Adds the candidate dependency package (FluidAudio) and its reviewed pins |
| Enhanced source files | `EnhancedModelManager.swift` and `EnhancedSpeechCapture.swift` are excluded from the app target | Included, and app resources are processed |
| Compile flags | None | `CLEAN_DICTATION_ENHANCED_CANDIDATE_REQUESTED` and `CLEAN_DICTATION_ENHANCED_CANDIDATE` in the packaged Release build |
| Distribution | Default source graph; a build from it isn't necessarily a release | The edition selected for 2.0.0 packaging, with pinned filing model sources and notices; model weights are not bundled |

See the [Enhanced Local test guidance](../TESTING.md#enhanced-local-candidate)
before selecting this graph. An ordinary contribution does not need a model
download.

## Design principles

- **Native and simple.** AppKit, SwiftUI, Foundation, and the macOS text system before any dependency or replacement control.
- **Local-first.** Ordinary notes and settings live in your Application Support directory; core note use has no server dependency.
- **Truthful persistence.** Mutations become visible through one state owner and are saved with atomic replacement and recovery data.
- **Bounded integration.** Dictation and agent access fail closed or fall back to a safe local result rather than broadening access.
- **Accessible and efficient.** Keyboard use, VoiceOver, Reduce Motion, contrast, idle CPU, memory pressure, and thermal state are architectural inputs, not afterthoughts.

Dependencies stay rare: a new one needs a concrete runtime or maintenance benefit, compatible licensing, a reviewed immutable resolution, and no unnecessary effect on the ordinary app's size, network behavior, or idle resources. The ordinary package pins the Model Context Protocol Swift SDK and Sparkle; the release build also pins FluidAudio through [`Packages/FleckEnhancedCandidateDependencies`](../Packages/FleckEnhancedCandidateDependencies/Package.resolved). Their resolutions are recorded in the lockfiles.

## Repository map

| Path | Responsibility |
| --- | --- |
| `Sources/FleckCore/` | Local models, mutations, persistence, recovery, search, backlinks, personal dictionary, and agent policy and mutation engines. |
| `Sources/FleckAgentProtocol/` | Typed local IPC protocol and framing. |
| `Sources/FleckApp/` | Native macOS UI, editor, dictation, onboarding, settings, and the in-app IPC service. |
| `Sources/FleckAgentBridge/` | MCP/CLI helper (`fleck-agent`), tool registry, and Unix-socket client. |
| `Sources/CFleckEventHTTP/` | Outbound transport for approved event callbacks. |
| `Sources/FleckModelEvaluation/` | Deterministic local-model evaluation support. |
| `Sources/FleckCaptureLab/` | Developer capture tooling. |
| `Tests/` | Swift tests and privacy-safe fixtures. |
| `Scripts/` | Build, validation, audit, and profiling entry points. |
| `Packages/` | Enhanced candidate dependency package. |
| `docs/` | Release policy and notes, build identity, design, evaluation, performance, testing, and theme documents. |
| `docs/licenses/` | Pinned native and model license and notice texts staged into release packages. |
