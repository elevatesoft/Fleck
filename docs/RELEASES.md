# Releases

## Release cadence

Fleck can ship small, signed patch releases as soon as they're ready. The
maintainer decides what to promote and when. Approval to test, retain, merge,
or accept a candidate isn't approval to tag or publish it. Private candidates,
including the full development edition, stay private.

### Promotion checklist

1. Project only the approved public edition onto the current public `main`.
   Review the exact diff and newly reachable history for private content and
   verify source and binary redistribution rights, including assets and
   dependencies. Keep the dated `CHANGELOG.md` entry and
   `docs/release-notes/<version>.md` with the release source. The notes cover
   user-visible changes, requirements, upgrade steps, and limitations.
   Regenerate and commit `Sources/FleckApp/Resources/FleckChangelog.json` and
   `FleckChangelogMedia` with `Scripts/generate-changelog-resource.py` so the
   in-app Changelog matches. Release images are committed at a maximum of
   1400px wide; full-size originals live on the GitHub release and docs site.
2. Require the existing green CI gates on the exact final `main` commit.
   Verify the public edition with synthetic native fixtures and cover the
   relevant accessibility, privacy, failure recovery, and resource checks.
   Test a fresh install and supported upgrades on clean Apple silicon Macs.
   Don't claim compatibility on an untested OS or configuration.
3. Build from that commit in Release configuration with an approved,
   committed, versioned release packager. Verify the edition, bundle ID,
   executable, encoded bundle version, build number, UUID, architecture and
   deployment target. Verify no development access, held features, or model
   weights are present. Sign nested code and the app with the intended
   Developer ID and reviewed hardened-runtime entitlements unless the owner
   expressly approves the app-signing exception below for that release.
   With Developer ID, require accepted notarization and staple the app before
   creating the final archive. Preserve framework symlinks and verify strict
   signatures after fresh extraction. On the Developer ID route, also verify
   the staple and Gatekeeper on the extracted app. Record the source
   commit/tree, exact artifact, executable and final ZIP SHA-256, signer, and
   notarization result. A local or CI candidate isn't a release artifact.
4. With explicit publication approval, create an annotated `v<version>` tag
   on that commit. Prepare the [GitHub Release](https://github.com/elevatesoft/Fleck/releases)
   with the verified ZIP, SHA-256 checksum and reviewed notes, then publish.
   Signed out, check the tag, release page, actual asset name, download,
   checksum and feedback links. Don't overwrite an already published archive
   or retarget its tag.
5. Promote the approved stable feed only after the artifact is public and
   verified. Recheck the signed-out feed and enclosure and the installed app's
   update behavior before announcing. If a gate fails, stop. To withdraw a
   bad live item, restore the last known-good signed feed or sign a corrected
   feed that omits it. A replacement binary needs a new version and identity.

## Version progression ladder

`VERSION` is the product-version authority (see [build identity](build-identity.md)).
Bump PATCH for small fixes and features; a substantial feature set needs an
explicit MINOR decision. On a beta line, a product bump resets the suffix to
`beta.1`; a prerelease-only iteration increments `beta.N` without changing the
numeric version. Removing the suffix requires explicit owner approval. Stable
releases have no prerelease suffix and aren't marked **Pre-release**.

Update `VERSION` and its dated changelog entry together with the product
change. Before promotion, check local version and build records and public
tags and releases. The public version advances past internal versions already
used; never reuse a version for different content. Rebuilding unchanged source
allocates a new build number and UUID, not a new public release.

## Update channel and preview upgrades

- With approved distribution signing and a verified stable feed, use
  **Check for Updates…** in the menu-bar menu or Settings → About. Fleck does
  not contact the feed on a schedule. Nothing downloads until the user
  chooses **Install Update**. Until discovery is verified and enabled in the
  packaged app, direct users to GitHub Releases for manual downloads.
- Before enabling discovery, verify the packaged feed URL and public key,
  the appcast signature, and the final ZIP enclosure signature, URL and byte
  length. Check the actual GitHub asset URL against the client's allowlists,
  and the appcast identity, OS and architecture constraints against the
  package receipt. Test an older stable client of the same edition, a
  current client, an incompatible client and an invalid feed. Use a dedicated
  stable feed and stable flavor; confirm private and preview clients can't
  cross into it. GitHub's Pre-release flag alone doesn't isolate an appcast.
- Rehearse feed promotion and withdrawal with test assets. Follow
  [Sparkle's publishing guidance](https://sparkle-project.org/documentation/publishing/)
  and keep signing credentials out of source, public receipts and logs.
- Test manual migration from the actual published Developer Preview ZIP
  using backed-up synthetic data. Check notes, attachments, settings and
  permission prompts. Make sure the old app can't accidentally launch
  alongside the new one against the same store. Rehearse restoring the
  backup; don't assume an older app can read the upgraded store. Publish
  manual steps and limitations only after verifying them.

## Usage reporting and editions in stable builds

For a public stable build with usage reporting, provide the approved US
PostHog project's ingestion-only token in `FLECK_POSTHOG_PROJECT_TOKEN` to
both `stamp` and `package` in
[`Scripts/fleck-stable-update-package.py`](../Scripts/fleck-stable-update-package.py).
The token is embedded in the signed app, so never use a personal API key.
Leave the variable unset at both steps to produce an app with no usage
reporting option.

The stable and manual release packagers take `--edition apple-speech` (the
default) or `--edition full`. The full edition ships the pinned filing model
source (`Contents/Resources/FilingModelSource`: the graphs, vocabulary and
`recipe.json`, verified by `Scripts/verify-filing-models.sh --app-source`) and
no filing model weights; `Scripts/check-release-size.sh --edition full`
requires that source, rejects any bundled `FilingModels` weights, and still
bans other model weights.

## First stable release: app-signing exception

The [first public stable release, 1.13.0](https://github.com/elevatesoft/Fleck/releases/tag/v1.13.0),
uses the exact qualified Build 390 archive. It was ad-hoc signed without Apple
notarization and supports user-confirmed, Ed25519-signed updates. For this
release, use the explicit ad-hoc
profile in [Stable updates](stable-updates.md), not the manual packager that
omits Sparkle. Build the approved public Apple Speech-only edition in Release
mode from exact green `main`. Don't reuse a private, development, or
`ci-unverified` artifact. This exception doesn't extend to later releases.

Before publication, verify the quarantined bootstrap and preview migration
on a clean supported Mac. Record what Gatekeeper and the microphone and
Speech permissions actually do. Verify that the signed updater refuses an
invalid feed and a corrupt or incorrectly signed ZIP, doesn't download on
decline, and replaces and relaunches Fleck at the same installed path after
consent, with user data intact. A local ZIP, strict ad-hoc signature, and
SHA-256 don't replace these checks or Sparkle's feed and enclosure signatures.
Stop if any gate fails rather than switching the release to manual downloads.
Disclose the lack of Developer ID and notarization before the download links
in the GitHub and website release notes. Don't instruct users to disable Gatekeeper.

## 2.0.0 release: app-signing exception

On 2026-12-23 the owner approved releasing 2.0.0 without Apple Developer ID or
notarization, as 1.13.1 through 1.15.1 were released: ad-hoc signed, with the
same Ed25519 update signing and canonical feed. This exception covers the
2.0.0 full edition only and doesn't extend to later releases.

Build the approved public full edition in Release mode from exact green `main`
with the committed full-edition packagers and the explicit ad-hoc profile in
[Stable updates](stable-updates.md). First stage the unsealed Sparkle app:

```sh
python3 Scripts/fleck-manual-release.py --edition full --stage-sparkle \
  --source-commit "$RELEASE_COMMIT" --ci-run "$CI_RUN_ID" --output "$RELEASE_OUTPUT"
```

The app ships the filing model graphs and vocabulary from
`Assets/FilingModelSource` with `recipe.json`, and no filing model weights; it
downloads those from their publishers at runtime. Don't reuse a private, development,
or `ci-unverified` artifact. Use the build number, UUID, and UTC date from
`sparkle-stage-receipt.json` for both `stamp` and `package`:

```sh
python3 Scripts/fleck-stable-update-package.py stamp --edition full \
  --signing-profile ad-hoc --public-key "$PUBLIC_KEY" --app "$APP" \
  --source-commit "$RELEASE_COMMIT" --build-number "$NUMBER" \
  --build-id "$BUILD_ID" --build-date "$BUILD_DATE"
```

Sign the Sparkle services, Autoupdate and Updater first, preserving their
reviewed entitlements, then the framework, the helper
(`com.harryjin.fleck.agent`) and the app (`com.harryjin.fleck`), without
`--deep`. Sign the app with the stable designated requirement the 2.0.0
builds use, so a 2.0.0 build's macOS privacy grants can carry to later 2.0.0
builds:

```sh
codesign --force --sign - --identifier com.harryjin.fleck \
  --requirements '=designated => identifier "com.harryjin.fleck"' "$APP"
```

Then package with the same inputs and a fresh versioned `--output` directory:

```sh
python3 Scripts/fleck-stable-update-package.py package --edition full \
  --signing-profile ad-hoc --public-key "$PUBLIC_KEY" --app "$APP" \
  --source-commit "$RELEASE_COMMIT" --build-number "$NUMBER" \
  --build-id "$BUILD_ID" --build-date "$BUILD_DATE" --output "$RELEASE_OUTPUT"
```

The packager verifies strict ad-hoc signatures on every architecture of the
required code, the full-edition release-size gate, the pinned filing models,
and the extracted file bytes and link targets. Keep the JSON receipt beside
the ZIP; `appCodeSigning: "ad-hoc"` and `appNotarized: false` describe the
app, not the ZIP's Ed25519 signature. Use the same approved Ed25519 public
key and update signing as 1.15.x, and independently verify the feed and final
ZIP signatures before promotion. An ad-hoc app has no Team ID for Sparkle's
same-team Developer ID archive fallback; Sparkle accepts the update through
the valid Ed25519 archive signature with the same key.

Before publication, verify on a clean supported Mac and record what actually
happens:

- The quarantined first open of the manual download.
- An in-app update from the published 1.15.1 ZIP, with backed-up synthetic
  data, that replaces and relaunches Fleck at the same installed path.
- What Gatekeeper, Microphone, Speech Recognition and Input Monitoring
  actually do after that update. macOS records an app's designated
  requirement when a permission is granted. 1.15.1's grants are recorded
  against its ad-hoc cdhash requirement, which no new build satisfies, so
  expect the 2.0.0 app to ask again for Microphone and Speech Recognition on
  first use, and to need Input Monitoring enabled in System Settings →
  Privacy & Security for the full edition's global dictation shortcut, which
  1.15.1 never requested. Neither edition requests Accessibility. Stop if a
  permission cannot be granted or the grant does not hold as recorded.
- That the signed updater refuses an invalid feed and a corrupt or wrongly
  signed ZIP, doesn't download on decline, and keeps user data intact.

Disclose the lack of Developer ID and notarization before the download links
in the GitHub and website release notes, with the first-open steps below.
Don't instruct users to disable Gatekeeper, and don't say permissions carry
over from 1.15.x.

The release notes' `## Download and install` section keeps the 1.15.x wording
and adds the update's permission facts:

> Requires an Apple silicon Mac with macOS 14 or later.
>
> Fleck 2.0.0 is ad-hoc signed. It is not signed with Apple Developer ID or
> notarized, and Gatekeeper may block the first launch. Verify the ZIP checksum.
> If you trust that copy, follow [Apple’s instructions for opening a blocked app](https://support.apple.com/guide/mac-help/open-an-app-by-overriding-security-settings-mh40617/mac).
> Do not disable Gatekeeper. Sparkle separately verifies the signed update feed
> and archive.
>
> Download the arm64 app ZIP and `SHA256SUMS.txt` from the
> [Fleck 2.0.0 release](https://github.com/elevatesoft/Fleck/releases/tag/v2.0.0),
> not the GitHub source archive. Verify the checksum, extract the app, and quit
> Fleck before replacing the installed copy. Keep the downloaded ZIP and confirm
> the version in **Settings → About**.
>
> Fleck 1.13.0 through 1.15.1 can update in the app from **Check for Updates…**
> once the signed feed is live. Nothing downloads until you choose **Install
> Update**. After updating from 1.15.x, macOS asks again for Microphone and
> Speech Recognition when you next dictate, and the full edition's global
> dictation shortcut needs Input Monitoring enabled in System Settings →
> Privacy & Security.

## 2.0.1 release: app-signing exception

On 2026-12-31 the owner approved releasing 2.0.1 without Apple Developer ID or
notarization, signed the same way as 2.0.0. This exception covers the 2.0.1
full edition only and doesn't extend to later releases.

Follow the 2.0.0 steps above with `Scripts/build-public-release.sh`, which uses
the same designated requirement and Ed25519 update signing. The owner tries the
packaged ZIP before anything is published. Publish that exact ZIP, without
rebuilding it, and change the stable feed only after the owner confirms it works.

2.0.0 and 2.0.1 share the designated requirement
`identifier "com.harryjin.fleck"`, so expect permissions given to 2.0.0 to
carry over. Before the feed changes, test an in-app update from the published
2.0.0 ZIP and record what actually happens. 1.15.1's permissions don't carry
over.

## 2.0.2 release: app-signing exception

On 2027-01-01 the owner approved releasing the 2.0.2 full edition without
Apple Developer ID or notarization, signed ad-hoc as in 2.0.1. This
exception does not extend to later releases.

Follow the 2.0.1 process for the full edition only. Keep the same
designated requirement and Ed25519 update key. Build from exact green `main`,
and test the exact ZIP from the published 2.0.1 with synthetic notes before
changing the feed. Keep the previous signed feed and ZIP for rollback.

This release fixes text lost or saved in the wrong row when an agent edits
the same table while someone types in a cell. If the agent deletes the whole
table, unsaved cell text is still lost. See the
[2.0.2 release notes](release-notes/2.0.2.md).

## First public Developer Preview: 1.1.2-beta.2 (historical)

On 2026-09-18 the owner decided to publish the first public **Developer Preview**
as version `1.1.2-beta.2`, built from the newest reviewed source: the
editor-toolbar integration, the stabilized Agent Activity scrollbar, and the CI
verification fixes, together with the accumulated development history below.
This decision superseded the earlier 0.x public-preview series guidance.
The [published preview](https://github.com/elevatesoft/Fleck/releases/tag/v1.1.2-beta.2)
was locally signed and not notarized. The historical checklists below are
records of the intended gates, not exceptions for a new release.

- The release notes and first-launch onboarding (in-app onboarding is not
  packaged) live in
  [`release-notes/1.1.2-beta.2.md`](release-notes/1.1.2-beta.2.md).
- The `1.x` line is both the development identity series and the public preview
  series. `1.1.2-beta.1` remains the internal development record; the first
  public preview advances to `1.1.2-beta.2` so no published build is ever
  mistaken for an internal one or for a stable release.
- A preview label stays visible until compatibility and support promises are
  ready for an official release.

Do not create retroactive release entries or imply that an untagged development
bundle was publicly shipped.

### Source preview phase (archived)

The repository was public as a source preview before 1.1.2. That phase is
complete; the checklist below is the historical record of its gates.

## Source preview checklist

The source preview publishes source and retained Git history for inspection. It
does not publish a signed or notarized app, GitHub Release, supported release,
or downloadable binary.

### Source identity and history

- [x] The reviewed launch changes are merged. The source baseline before this
      documentation update is `0fb88088febbde7e0e8e003cd2aadf0b1c4c5a91`
      with tree `2a9032097937b1a15e486a342998d155f64e0790`.
- [x] The maintainer approved MPL-2.0 for Fleck-owned source and documentation
      in the current tree, subject to the documented third-party, data, and
      brand boundaries. Earlier revisions keep their accompanying licenses.
- [x] The maintainer accepted publication of the complete history reachable
      from all 15 remote heads reported by the launch audit, including retained
      author metadata and historical path text. The audit found no remote tags.
      Current-tree sanitization is not history erasure.
- [x] The maintainer confirmed publication and unchanged source-review
      redistribution rights for the current and retained brand, generated, and
      captured assets identified in [`BRANDING.md`](../BRANDING.md), subject to
      its operating-system and third-party rights carve-outs.
- [x] A fresh post-merge inventory found 14 remote heads and no tags after the
      merged launch branches were removed. The earlier 15-head approval remains
      the historical publication record; a fixed head count is not a gate for
      later reviewed pull-request work.
- [ ] Confirm the final current tree contains no secrets, local paths, private
      fixtures, signing material, model weights, or internal-only files.

### Security and participation

- [x] The `exterminatorrat/Fleck` repository is public without an announcement.
      Its API reports ordinary issues and pull requests enabled, with pull
      requests allowed from all eligible contributors.
- [x] GitHub private vulnerability reporting is enabled. Authenticated and
      anonymous repository-setting reads report it enabled, the external
      [report URL](https://github.com/exterminatorrat/Fleck/security/advisories/new)
      reaches GitHub's sign-in flow, and [`SECURITY.md`](../SECURITY.md) names
      that route.
- [x] The owner confirmed that an outside private test report was submitted and
      its maintainer notification was visible. This delivery check does not
      establish a response or remediation timeline.
- [x] The owner approved email to [Harry](mailto:harrythemen@outlook.com) as the
      private Code of Conduct reporting route, and the public documents name the
      route and recipient separately from GitHub private vulnerability
      reporting.
- [x] The owner confirmed that a conduct test email was visible in Harry's
      receiving inbox. This delivery check does not establish a response or
      resolution timeline.
- [x] Ordinary issue and pull-request intake is enabled. The issue chooser
      returned HTTP 200 after GitHub's login redirect, and the issue and pull
      request template sources were inspected.
- [ ] Confirm the issue forms render after an authenticated GitHub sign-in.
- [ ] Announce the source preview only after the final source identity, CI,
      merge, security- and conduct-report delivery, and launch-document gates
      are complete.

### Source verification

- [x] GitHub Actions [run
      34543017175](https://github.com/exterminatorrat/Fleck/actions/runs/34543017175)
      passed at the exact `0fb88088febbde7e0e8e003cd2aadf0b1c4c5a91`
      baseline: 2,268 ordinary tests in 31 suites, 2,476 Enhanced tests in 34
      suites, all seven website tests, the website build, and the release checks
      passed.
- [x] A local website verification on 2026-09-11 used Node.js 26.7 and
      npm 12.0.2 against the same source baseline. `npm ci`, full and
      production-only audits with zero reported vulnerabilities, all seven
      website tests, and the production build passed; the lockfile was
      unchanged. At that time, Main CI separately covered the declared Node.js
      22.12 baseline.
- [ ] After this documentation update is merged, require green GitHub CI at the
      exact resulting source commit before an announcement.
- [ ] Confirm the MPL-2.0 license, notices, third-party attributions, dependency
      pins, and reserved-brand language match the source-preview tree.

## 1.1.2-beta.2 binary distribution checklist (historical)

### Candidate and verification

- [ ] Build from the exact synchronized release commit, not an older `.app`.
- [ ] Run the ordinary non-launching macOS validator and require green GitHub CI.
- [ ] Run packaged native checks in a disposable macOS account with reviewed
      synthetic fixtures; retain only sanitized evidence.
- [ ] Complete accessibility, keyboard, privacy, memory, CPU, energy, sleep/wake,
      and failure-recovery checks relevant to the candidate.
- [ ] Keep Enhanced Local disabled unless every separate model quality,
      integrity, licensing, attribution, resource, and distribution gate is
      explicitly approved.

### Distribution

- [ ] Set the version and build metadata, sign with the intended Developer ID,
      use the reviewed hardened-runtime and entitlement configuration, notarize,
      staple, and verify Gatekeeper on a clean Mac.
- [ ] Record the source commit, absolute built artifact, bundle identifier,
      executable SHA-256, archive SHA-256, signature identity, and notarization
      result.
- [ ] Create the annotated tag and GitHub Release notes only after the accepted
      artifact and source agree; attach checksums and accurate limitations.

### Launch materials

- [ ] Capture new screenshots from the accepted release candidate. Use synthetic
      notes, check every frame for private data, and provide useful alt text.
- [ ] Prepare a concise announcement for the chosen social channels without
      claiming unavailable features or support.
- [ ] Add sponsorship or funding links only if the maintainer selects and
      verifies an account. Sponsorship is optional; do not create a placeholder
      funding file.

After release, verify the tag, release page, artifacts, checksums, download path,
security route, and issue templates as an outside visitor.
