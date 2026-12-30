<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/Brand/fleck-lockup-white.png">
    <img src="Assets/Brand/fleck-lockup-black.png" alt="Fleck" width="240">
  </picture>
</p>

<h1 align="center">Mac notes for you and your AI agents</h1>

<p align="center">
  A Markdown notebook that lives in your menu bar.<br>
  Hold a key in any app to talk, and share only the notes you choose with your AI apps.
</p>

<p align="center">
  <a href="https://github.com/elevatesoft/Fleck/releases/latest"><strong>Download for Mac</strong></a> ·
  <a href="https://tryfleck.app">Website</a> ·
  <a href="#what-you-can-do">Features</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#under-the-hood">Under the hood</a>
</p>

<p align="center">
  <a href="https://github.com/elevatesoft/Fleck/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/elevatesoft/Fleck?label=release&amp;color=456AF6"></a>
  <a href="#what-you-need"><img alt="macOS 14 or later, Apple silicon" src="https://img.shields.io/badge/macOS-14%2B%20Apple%20silicon-111827?logo=apple&amp;logoColor=white"></a>
  <a href="https://github.com/elevatesoft/Fleck/actions/workflows/ci.yml?query=branch%3Amain"><img alt="CI status for main" src="https://github.com/elevatesoft/Fleck/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <a href="LICENSE"><img alt="License: MPL-2.0" src="https://img.shields.io/badge/license-MPL--2.0-456AF6"></a>
</p>

<p align="center">
  <img src="docs/images/fleck-webhook-retries-dark.jpg" width="820" alt="A Fleck note called Webhook retries, with two findings, three lines of code and a checklist. Folders and note tabs run along the top.">
</p>

Click the menu bar icon and write the thing down, or hold a key and say it. Fleck turns speech into text on your Mac and saves it to your notes, next to your tabs, folders, tables and charts. When you want help from Claude Code, Codex or Cursor, share a single note or a whole folder and leave the rest private. It's free and open source, with no account and no subscription.

## What you can do

### Talk

Dictation is optional and works in English (US).

- **Hold a key, in any app.** Pick a talk key, hold it, speak and let go. A small pill shows while Fleck listens. Double-tap the key to go hands-free.
- **Filing.** With your cursor in a Fleck note, the words go there. Otherwise Fleck looks for a matching note and uses Inbox when it isn't sure. With the filing models installed, start with a note's name to help Fleck file the rest there. You don't have to pause after the name, even in a long dictation.
- **Improve wording.** An optional local model can fix grammar and remove filler words after you dictate. If its rewrite isn't used, Fleck keeps the text it already saved.
- **Vocabulary.** Fleck uses the spellings you add to Vocabulary when it hears a match, even if it sounds like an ordinary word. Fleck is more cautious with spellings it suggests.
- **Dictation History.** Fleck keeps your text for 30 days. A recording that doesn't get transcribed is saved on your Mac, even if you quit Fleck or have history turned off. It stays until Fleck transcribes it or you delete it in Dictation History.

All of this runs on your Mac. During setup you can download NVIDIA's Parakeet voice model, which brings the filing models and a wording model of about 1 GB with it. Without them, Fleck uses Apple's on-device speech recognition.

<p align="center">
  <img src="docs/images/fleck-dictation-pipeline-dark.jpg" width="820" alt="Diagram of dictation. Speech becomes text with Parakeet or Apple Speech, then Vocabulary and rules apply. With the cursor in a note, the words go there. Otherwise filing models pick a matching note, or Inbox when they are not sure. Improve wording can then reword the saved text.">
</p>

### Write

- **Menu bar or window.** Open Fleck from the menu bar, or pin it as a window you can size separately.
- **Formatting without the fuss.** Headings, lists, checklists, inline code, text color and highlights are all in the toolbar. Your notes save as readable Markdown files.
- **Tables you type into.** Click a cell and type. Tab and Return move between cells, and columns sort and align from their headers.
- **Charts from your tables.** Turn a table into a bar, line, area, stacked or donut chart. The data stays a plain Markdown table.
- **Images.** Paste or drop a picture into a note, then resize or rotate it. Fleck keeps its own local copy.

<p align="center">
  <img src="docs/images/fleck-checkout-latency-dark.jpg" width="820" alt="A note called Checkout latency, with a table of response times for four releases and a bar chart of the p95 column.">
</p>

### Stay organized

- **Tabs and folders.** Keep several notes open and file the rest.
- **Search.** Find notes, folders and actions from one search panel.
- **Links and backlinks.** Type `[[` to link to another note, and see which notes link back to the one you're reading.
- **File shortcuts.** Link to a file on your Mac, then open it or show it in Finder from the note.
- **Trash and recovery.** Deleted notes stay in Trash for 30 days, and Fleck keeps a recovery copy of your library.
- **Import and export.** Bring in text or Markdown. Export as text, Markdown or RTF.

<p align="center">
  <img src="docs/images/fleck-backlinks-dark.jpg" width="820" alt="The Backlinks panel in Capy Dark, showing four sample notes that link to Webhook retries.">
</p>

### Work with your AI apps

- **Set up from Settings.** Fleck has guided setup for Cursor, VS Code, Claude Code, Codex, OpenCode, GitHub Copilot CLI and Antigravity. Other local [MCP](https://modelcontextprotocol.io) clients can connect with a command or JSON.
- **You pick the notes.** A new connection sees nothing. Set each note to Off, Read, or Read & Write, or share a folder with or without its future notes.
- **See what changed.** Agent Activity shows each edit with line diffs where available, and you can undo eligible changes.
- **Your edits are safe.** If a note changed since the agent last read it, Fleck rejects the agent's write instead of overwriting yours.
- **Keep notes off limits.** Exclude a note or folder from every agent at once, or revoke a connection at any time.

<p align="center">
  <img src="docs/images/fleck-sharing-notes-dark.jpg" width="820" alt="Edit Capabilities for Codex. One note is set to Read &amp; Write, one to Read and one to Off, and the Checkout folder includes future notes.">
</p>

<p align="center">
  <img src="docs/images/fleck-agent-update-dark.jpg" width="820" alt="A note called Release 2.4 with a banner above it that reads: Codex updated Release 2.4. The banner has an Undo button.">
</p>

### Make it yours

- **Twelve themes.** Each comes in light and dark, with a Solid or Liquid Glass window.
- **Your own background.** Add a photo behind your notes and adjust its blur, dimming, fade and grain.
- **Fonts and shortcuts.** Choose the editor font and size, and set your own keyboard shortcuts.

## Install

1. Download the **Fleck app ZIP** from the [latest release](https://github.com/elevatesoft/Fleck/releases/latest). Skip the files named "Source code"; they don't contain the app.
2. Open the ZIP and drag Fleck into **Applications**.
3. Open Fleck. Setup walks you through your first note, dictation and connecting an AI app, and you can skip the parts you don't want. After that, Fleck lives in the **menu bar**, not the Dock.

**If macOS blocks the first launch:** Fleck isn't signed with an Apple Developer ID or notarized, so macOS may stop it. If you trust the copy you downloaded, open **System Settings → Privacy & Security**, scroll to Security and click **Open Anyway** ([Apple's guide](https://support.apple.com/guide/mac-help/open-an-app-by-overriding-security-settings-mh40617/mac)). You don't need to turn off Gatekeeper.

To verify the download first, put `SHA256SUMS.txt` from the same release next to the ZIP and run:

```sh
cd ~/Downloads
shasum -a 256 -c SHA256SUMS.txt
```

**Updating:** choose **Check for Updates…** in Settings → About. Nothing downloads until you choose **Install Update**. If you're replacing the app by hand, quit Fleck and move the old copy aside first. Your notes and settings stay where they are, but macOS can ask for the dictation permissions again. Coming from the Developer Preview? Back up your notes and follow the [1.13.0 upgrade steps](docs/release-notes/1.13.0.md#download-and-install).

**Uninstalling:** quit Fleck and move it to the Trash. Your notes stay in `~/Library/Application Support/Fleck` until you delete that folder.

### What you need

- A Mac with Apple silicon
- macOS 14 Sonoma or later
- For the optional wording model, 2 GB of free space

## Privacy

Fleck has no account and no cloud sync. Your notes are ordinary files on your Mac, and your voice is never sent to the cloud.

**Usage reports are on by default. If you turned them off in Fleck 1.15, they stay off. A choice from an older version may not carry over, so check Settings → General → Privacy.** The reports are anonymous. They help improve Fleck and contain feature counts and rough timings, such as how fast notes save. They never include your notes, searches, file names, recordings or transcripts, or an ID for you or your Mac. To turn them off, open **Settings → General → Privacy**.

| What else uses the network | When |
| --- | --- |
| **Models** | They download from Hugging Face when you choose the voice model. |
| **Update checks** | Only when you ask. Fleck doesn't check on a schedule. |
| **AI apps** | They see only what you share. If the app uses an online model, notes it reads can be sent to that provider. |

| macOS permission | What it's for |
| --- | --- |
| **Microphone** and **Speech Recognition** | Dictation |
| **Input Monitoring** | The talk key, so Fleck notices when you hold it. Fleck doesn't read or store ordinary keys. |

Writing notes needs none of these. Notes aren't encrypted by Fleck, so other software running under your macOS account can read them. The [privacy page](docs/privacy.md) lists everything a usage report contains.

## Under the hood

Fleck is a Swift 6 app: SwiftUI for the interface, and AppKit's `NSTextView` for the editor, so selection, spelling, undo, input methods and VoiceOver come from macOS. There's no web view.

<p align="center">
  <img src="docs/images/fleck-architecture-dark.jpg" width="820" alt="Diagram of how a change reaches your notes. Typing goes straight to AppState, voice goes through local models, and an AI app goes through fleck-agent, a private socket, and access and revision checks. AppState saves through LocalStore to Markdown files.">
</p>

- **One path for every change.** Typing, dictation and agent edits all go through the same state owner. Files are replaced atomically, with a previous-generation snapshot for recovery.
- **Models that run locally.** Speech uses [Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) or Apple Speech, filing uses two small Core ML models (E5-small-v2 and MiniLM), and wording uses Qwen3-1.7B with Fleck's own adapter. Your words are saved first and improved after.
- **A local Agent Connector.** The `fleck-agent` helper offers 13 MCP tools for listing, reading, editing and undoing. It reaches the app over a same-user Unix socket, with no inbound HTTP listener, and keeps credentials in private local files.
- **Writes that can't clobber.** Each agent write names the revision it expects and carries an operation ID, so stale edits are rejected and retries don't duplicate.
- **Pinned dependencies.** The app builds on the [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk), [Sparkle](https://sparkle-project.org) for updates, and [FluidAudio](https://github.com/FluidInference/FluidAudio) for Parakeet. Every version is locked.

[How Fleck works](docs/how-it-works.md) covers the package graph, storage, dictation pipeline and full tool list. [Architecture](ARCHITECTURE.md) defines the system boundaries.

## Build it yourself

You need Xcode 26 or later with the macOS 26 SDK. The Command Line Tools alone aren't enough.

```sh
git clone https://github.com/elevatesoft/Fleck.git
cd Fleck
Scripts/run-nonempty-swift-tests.sh '^.+$'   # build the package and run its tests
```

The tests can open windows and change focus, so run them in a separate macOS account or session with sample content. [Testing](TESTING.md) covers focused tests and packaging the app. This builds the Apple Speech-only version. [How Fleck works](docs/how-it-works.md#the-release-build-and-its-models) explains how the release build differs, and `main` can be ahead of it.

## Contributing

Bug reports, ideas and focused pull requests are welcome. Start with the [contributing guide](CONTRIBUTING.md), and use sample text rather than your own notes in reports.

## Help

- **Using Fleck:** [support@tryfleck.app](mailto:support@tryfleck.app)
- **Ideas and feedback:** [feedback@tryfleck.app](mailto:feedback@tryfleck.app)
- **Bugs:** [GitHub Issues](https://github.com/elevatesoft/Fleck/issues)
- **Security problems:** report them [privately](SECURITY.md)

## Documentation

- [Privacy](docs/privacy.md): what is stored and what can use the network
- [How Fleck works](docs/how-it-works.md): a technical tour with diagrams
- [Architecture](ARCHITECTURE.md): system boundaries and design constraints
- [Implementation status](IMPLEMENTATION_STATUS.md): what's in the source and what's in the app
- [Testing](TESTING.md): automated checks, packaging and manual tests
- [Changelog](CHANGELOG.md) and [release policy](docs/RELEASES.md)
- [Product](PRODUCT.md), [build identity](docs/build-identity.md) and the [documentation archive](docs/archive/README.md)
- [Code of Conduct](CODE_OF_CONDUCT.md)

## License

Fleck's source and documentation are available under the [Mozilla Public License 2.0](LICENSE), within the limits set out in [NOTICE](NOTICE). The Fleck name and logo are [reserved separately](BRANDING.md). Dependencies and downloaded models keep their own licenses, listed in the [third-party notices](THIRD_PARTY_NOTICES.md).
