# Implementation status

Fleck has a public stable app. This page describes the public source, which
can be ahead of the latest download or include features that aren't packaged
in it. See [Architecture](ARCHITECTURE.md) and [Testing](TESTING.md) for
implementation and verification details.

## Ordinary graph

Implemented in the default Swift package graph, not necessarily in the
downloadable stable edition:

- native menu-bar and pinned-window note surfaces;
- local notes, tabs, folders, search, backlinks, file references, transfer,
  30-day Trash, and recovery;
- AppKit editing with native undo, formatting, lists, and checklists;
- atomic local persistence with readable bodies and recovery data;
- Apple on-device speech, personal-dictionary handling, faithful cleanup, local
  text history, and Inbox-safe Smart Capture;
- optional system Foundation Models cleanup/routing on supported macOS 26 hosts;
- the local profile-scoped Agent Connector, explicit grants, activity, revision
  checks, idempotent mutations, and Undo;
- Swift tests, packaging scripts, and boundary audits.

The deployment minimum is macOS 14. Building the current source requires Xcode
26 or later with the full macOS 26 SDK and Swift 6.

## Experimental graph

Enhanced Local is an opt-in debug candidate selected with
`FLECK_ENHANCED_CANDIDATE=1`. It contains candidate Parakeet speech and Gemma
cleanup/routing work, model installation and integrity checks, resource-pressure
handling, and separate tests.

It is not enabled in the ordinary graph, not accepted for release builds, and
not approved for distribution. Candidate model quality, license/attribution,
artifact integrity, resource use, and device coverage remain release gates.

## Release status

- Fleck [1.13.0](docs/release-notes/1.13.0.md) was the first public stable
  release. Its Apple Speech edition dictates from the Notes toolbar; it doesn't
  ship the full dictation pipeline of the default source graph.
- Get the current stable download, compatibility details, and checksum from
  [GitHub Releases](https://github.com/elevatesoft/Fleck/releases/latest).
- The first public Developer Preview, [1.1.2-beta.2](docs/release-notes/1.1.2-beta.2.md),
  remains a historical release. Its notes record the original verification;
  the [release policy](docs/RELEASES.md#first-public-developer-preview-112-beta2-historical)
  preserves the preview checklist.

See [Releases](docs/RELEASES.md) for the maintainer checklist.

## Not promised

Neither the stable app nor source experiments imply a commitment to cloud
sync, an account service, real-time collaboration, a plug-in marketplace, or
distribution of Enhanced Local models.
