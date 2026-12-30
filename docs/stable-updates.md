# Public stable updates

A public stable edition checks for updates when someone chooses
**Check for Updates…** in About or the status menu. Checking does not
download the app. Sparkle shows **Install Update** only for an eligible update.
Choosing it authorizes the verified update to replace Fleck when it quits; use
**Install and Relaunch** to finish immediately. Choosing **Not now**
doesn't download or install anything. There are no scheduled checks, automatic
downloads, or system profiling. Development, preview, and private packages have
no update feed or key and must stay that way.

Sparkle replaces the installed app at the same filename and path. On first
installation, the user renames only their installed copy to `Fleck.app` once;
Fleck does not rename it. Downloaded ZIPs, packaged apps, and retained builds
stay versioned and immutable. Verify the installed build in About, not from
the filename.

## Offline release notes

The public release's single `docs/release-notes/<VERSION>.md` contains an
`## In-app summary` section with a plain `### Title` and one to three plain,
single-line `- ` bullets. The packaged app reads its summary without going
online. A fresh install seeds the installed version; a subsequent upgrade can
show its summary once, and About can reopen it. The full release notes link
opens the corresponding public release tag on request.

On clean canonical public `main`, use the following for a manual-download
release after writing the matching release plist and before signing:

```sh
Scripts/fleck-stable-update-package.py stamp-notes --app "$APP" \
  --source-commit "$COMMIT" --build-number "$NUMBER"
```

This writes only the notes resource and rejects an updater key or feed URL.
It does not sign, package, enable updates, or authorize releases.

## Stable package gate

Use this only for an owner-approved public release after the gates in
[Releases](RELEASES.md) pass. Start from a clean checkout of the exact reviewed
canonical public `main` commit with green required CI. Confirm the live
`origin/main` SHA, reserve a stable `VERSION` and monotonically increasing
allocator build number and UUID, and create a fresh Release configuration
arm64 stage for the approved edition. An Apple Speech-only stage must not
contain a development stamp, model weights, or private provenance; the 2.0.0
full edition carries only its pinned filing model source
(`Contents/Resources/FilingModelSource`: the graphs, vocabulary and
`recipe.json`, verified by `Scripts/verify-filing-models.sh --app-source`) and
no filing model weights; the app downloads the two weight files at runtime. Keep the
established Fleck app identity and versioned filename.

From the approved first-stable release checkout, use the stage-only mode:

```sh
python3 Scripts/fleck-manual-release.py --stage-sparkle \
  --source-commit "$RELEASE_COMMIT" --ci-run "$CI_RUN_ID" --output "$RELEASE_OUTPUT"
```

Supply an existing output directory outside the repository. The builder
checks the live canonical `main` and all required jobs for that exact commit
before allocating a new identity. It builds the Apple Speech-only Release
graph with the pinned Sparkle framework and licenses, checks the main and
helper linkage, and stages the app without a feed or public key. For the full
edition, pass `--edition full`: the builder builds the full-edition Release
graph, stages the app bundle and the pinned filing model source
(`Contents/Resources/FilingModelSource`, verified with
`Scripts/verify-filing-models.sh --app-source`), and ships no filing model
weights. Read the build number, UUID, and UTC date from
`sparkle-stage-receipt.json` in the versioned directory and use them for both
`stamp` and `package`. The stage-only
command does not seal the app, create a ZIP, or authorize distribution.
Use a toolchain that still supports SwiftPM's native build backend. The
builder uses its linker-map layout to audit linked objects and refuses an
unrecognized layout.

Both signing profiles use the same canonical feed, owner-approved Ed25519
public key, stable identity, and explicit consent policy. Neither profile
signs the feed or archive. Do not stamp a Sparkle feed or key into a
manual-download build as a workaround.

### Default: Developer ID

Sparkle 2.10 supports a same-team Developer ID fallback for archive-key
rotation. Before enabling in-app updates on a future Developer ID release,
verify the required Ed25519 archive enforcement on that distribution
identity, independently of the signed appcast and the release-time checks.

Use `Scripts/fleck-stable-update-package.py stamp` before signing. Pass the
staged `--app`, the verified public `--source-commit`, allocated
`--build-number` and `--build-id`, UTC `--build-date`, and the owner-approved
Sparkle `--public-key` and Developer ID `--team-id`. The public key and team
must be provisioned before enabling this path; there are no defaults. The
packager cannot convert a development candidate into a public release.

Sign the intended arm64 app and helper and the pinned Sparkle framework and
all nested code with the intended Developer ID, hardened runtime and reviewed
entitlements. Before signing, ensure Fleck links Sparkle directly as
`@executable_path/../Frameworks/Sparkle.framework/Versions/B/Sparkle`, not
through a build-cache path or an unresolved runpath. Notarize and staple the
app. Then run
`Scripts/fleck-stable-update-package.py package` with the same arguments and
a fresh versioned `--output` directory. It verifies identity, strict nested
signatures, hardened runtime, model exclusion, staple and Gatekeeper on the
staged and freshly extracted app before leaving an immutable ZIP and printing
its exact asset URL, length, and SHA-256. Separately verify a quarantined
download on a clean Mac; a local staging assessment is not that test.

### Explicit exception: ad-hoc app code signing

Use `--signing-profile ad-hoc` for both `stamp` and `package` only with
release-specific owner approval. Use the same stamp and package arguments
as above, including `--public-key`, but omit `--team-id`; pass `--edition
full` with a full-edition stage. Missing or invalid Developer ID input never
selects this profile. The unsigned stage must already contain the approved
Release app for the edition (the Apple Speech-only app, or the full edition),
the arm64 helper, and pinned Sparkle 2.10.0 with its app-relative linkage and
framework symlinks. Use the stage-only command above, not the builder's
default manual-download mode.

After stamping, sign the Sparkle services, Autoupdate and Updater first,
preserving their reviewed entitlements, then the framework, the helper
(`com.harryjin.fleck.agent`) and the app (`com.harryjin.fleck`) with
`codesign --sign -`. Use the same app identity on every release. Don't
use `--deep` to sign. `codesign --sign -` alone gives an ad-hoc app a cdhash
designated requirement, which ties macOS privacy grants to that one build;
the 2.0.0 exception in [Releases](RELEASES.md) signs the app with an explicit
requirement instead so 2.0.0 builds share one. Package with the same stamp
inputs and a fresh versioned `--output` directory. The packager verifies strict ad-hoc signatures
on every architecture of the required code, the release-size gate, and the
extracted file bytes and link targets. Keep the JSON receipt alongside
the ZIP; `appCodeSigning: "ad-hoc"` and `appNotarized: false` describe the
app, not the ZIP's Ed25519 signature.

An ad-hoc app has no Team ID for Sparkle's same-team Developer ID archive
fallback. Keep the approved updater key consistent and independently verify
the feed and final ZIP signatures before promotion. This profile does not
obtain Apple notarization or prove Gatekeeper acceptance, permissions
continuity, or replacement and relaunch on a supported Mac.

### Both profiles

The stamp bundles the offline summary before signing. Packaging checks that
resource against the source after extraction and includes the same text as
`appcastSummary` in the receipt.

The allocator reservation, reviewed entitlements, and separately held Sparkle
signing key are release prerequisites. The Developer ID route also requires
the approved signing identity and notarization.
This gate does not provide them, upload assets, edit the appcast, or authorize
release.

## Canonical feed and promotion

- The only feed URL is
  `https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml`. Use the
  intended stable public repository only; do not rely on an owner rename or
  redirect for the feed or its enclosure URL.
- Upload the exact ZIP bytes at
  `https://github.com/elevatesoft/Fleck/releases/download/v<VERSION>/Fleck.<VERSION>.Build.<NUMBER>-arm64.zip`.
  Keep the versioned display filename locally; use the exact dot-separated
  asset filename above on GitHub. Never use a source archive, a prerelease,
  a `latest` alias, an encoded-space path, a package, or a delta.
- Every appcast item explicitly declares `sparkle:channel` as `stable` and
  `sparkle:hardwareRequirements` as `arm64`, with `sparkle:minimumSystemVersion`
  from the sealed app. `sparkle:version` equals `CFBundleVersion` and
  `sparkle:shortVersionString` equals the stable `VERSION`. The `fleck:` item
  fields `productVersion`, `buildID`, `bundleIdentifier`, and `buildFlavor`
  match the sealed app; the flavor is `public-stable` and the identifier is
  `com.harryjin.fleck`. Keep every listed item on this contract, including older
  items. Reject duplicate encoded versions. Both product and encoded build
  versions must increase for an upgrade, with a distinct build UUID.
- Write the receipt's `fleck:summaryTitle` and `fleck:summary1` through
  `fleck:summary3` fields that are present as XML text in that version's item,
  before signing the appcast. Escape values for XML rather than treating them
  as markup. The review sheet only uses the offered item's signed summary.
- With the approved Sparkle release tools and signing environment, sign the
  final ZIP's bytes and record its `length` and `sparkle:edSignature` on the
  application enclosure; sign the complete appcast after adding the entry.
  Independently verify both signatures against the shipped public key, the
  signed metadata against the sealed app, and the ZIP length and SHA-256
  against the release record. Never commit or print a private signing key.
- After the owner authorizes publication, verify the stable release and exact
  tagged asset signed out before promoting the signed feed. Keep a previously
  verified signed appcast for withdrawal and restore it if needed; don't point
  users to a prerelease or a lower build to compensate for a broken stable
  entry. Preview-to-stable migration stays a separate manual download.
