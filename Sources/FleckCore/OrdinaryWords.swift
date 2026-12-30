import Foundation

/// Whether a word is everyday English, judged from the macOS word list's lowercase entries.
/// Without the list every word counts as ordinary, which is the cautious answer.
public enum OrdinaryWords {
  public static let system: @Sendable (String) -> Bool = list(
    url: URL(fileURLWithPath: "/usr/share/dict/words")
  )

  /// What the list lacks: irregular forms, and words newer than it is.
  private static let missing: Set<String> = Set("""
    hang monday tuesday wednesday thursday friday saturday sunday january february march april
    may june july august september october november december forgave forgiven overcame withdrew
    undertaken undergone rewrote foresaw knives selves tv gotta kinda playlist voicemail
    coworker popup reboot modem firmware healthcare paperwork lifestyle boyfriend girlfriend
    adversarial affordance agentic allowlist animatable anymore app args artwork async
    asynchronously ate auditable auth automate automation autoplay autosave autoscroll backend
    backlink backslash backtab backtick baseline beaten became began begun behaviorally
    behaviour benchmark bent best better bitmap bitten blew blog blown boilerplate boolean
    bought bouncy box brainstorm breakpoint broke broken brought built byte callback callout
    cancellable canonicalization canonicalized canonicalizes carousel catalog caught changelog
    charset checkbox checklist checkmark checkpoint checksum children chose chosen classify
    clickable clipboard cmp codebase codec codesign colour composable confer confetti config
    configurable configurator const cooldown cooperative coordinate coordination coordinator
    copyable countdown crossfade customizable customization cybersecurity database dataset
    deallocated deallocates dealt debounce debug decodable decoders demo descriptor desktop
    deterministically dialog diff disambiguation disfluencies doctype download downloadable
    draggable drank drawn drew driven dropdown droppable drove drunk dug eaten editable email
    embeddings emoji endif endpoint enqueue entrypoint escalation ethnicity euro evaluator exec
    failover fallen faq farther faststart faux fed feet fell felt filename filesystem
    finalization fled flew flowchart flown focusability forgot forgotten fought found fps
    frontend frontmost froze frozen further gave given gone gonna goodbye got gotten grep grew
    grown handoff hangs hardcoded hashless held hexadecimal hid hidden hologram holography
    homepage hotspot html http hung hyperlink implementers inbox incrementally info
    initialization initializers inline installable internet intro ish italic json kanban kept
    keycap keychain keyframe keypress keystroke keyword kilometre knew known laggy laid laptop
    least led lent less lexeme lifecycle lit litre loadable localhost lockfile logout lost
    lowercase made mailto mappings marketplace max meant megabytes men metadata metre mic mice
    midpoint mishears mockup mom monospaced more multiword namespace nav neurodiversity newline
    nonactivating nonblank nonempty nonnumeric nonterminal nontrivial normalizable notarization
    numeric objc offline offscreen ok okay onboarding online ops orderings outdent overwritten
    packagers paid parseable pathname payload pixel plugin podcast popups prefilled preload
    prepended prioritized prioritizes prioritizing ran rang rasterization readback recomputable
    reconfiguration recoverably recursively redownload redrawn reenable reentrancy reentrant
    reentry refactor reformat regex reimplement reindex relaid relayout repo repro resizable
    restructure resynchronize retarget reusable rewritten ridden risen roadmap rode rose
    routable rtf rung runtime said sang sanitization sank sat scalability screenshot scrollable
    scrollbar semibold sent shaken shook shortcut shortlist shrank shrunk sidebar signup slept
    slid smartphone sold sought spent spoke spoken spreadsheet src standalone standby standup
    startup stole stolen stood storyboard strikethrough struck stuck stylesheet subcommands
    subdirectory subgraph submenu submodule subprocess substep substring subtree sung sunk swam
    swept swore sworn swum swung symlink taken takeover taught teeth thought threw thrown
    timeline timeout timestamp titlebar tokenization tokenizer told took toolbar toolchain toolkit
    tooltip tore torn trackpad tradeoff troubleshooting tuple typeface understood unformatted
    uninstall unpair unregister uppercase url userinfo username uuid validator var versa vibe
    viewport waitlist walkthrough wanna warmup waveform webinar website went whitespace wifi
    wiki wildcard woke woken women won wordmark wore workaround workflow workspace worldwide
    worn worse worst written wrote
    """.split(whereSeparator: \.isWhitespace).map(String.init))

  public static func list(
    url: URL, includingProperNames: Bool = false
  ) -> @Sendable (String) -> Bool {
    let words = WordList(url: url, includingProperNames: includingProperNames)
    return { words.contains($0) }
  }

  private final class WordList: @unchecked Sendable {
    private let url: URL
    private let includingProperNames: Bool
    private let lock = NSLock()
    private var words: Set<String>?

    init(url: URL, includingProperNames: Bool) {
      self.url = url
      self.includingProperNames = includingProperNames
    }

    func contains(_ word: String) -> Bool {
      lock.lock()
      defer { lock.unlock() }
      if words == nil {
        let lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n")
        words = Set(lines.compactMap { line in
          if includingProperNames { return line.lowercased() }
          return line.first?.isLowercase == true ? String(line) : nil
        })
      }
      guard let words, !words.isEmpty else { return true }
      // Numbers and contractions ("2", "don't") are ordinary whatever the list says.
      if !word.contains(where: \.isLetter) { return true }
      var lower = word.lowercased().replacingOccurrences(of: "’", with: "'")
      if ["'t", "'m", "'re", "'ve", "'ll", "'d"].contains(where: lower.hasSuffix) { return true }
      if lower.hasSuffix("'s") { lower.removeLast(2) }
      return stems(lower.trimmingCharacters(in: .punctuationCharacters))
        .contains { words.contains($0) || OrdinaryWords.missing.contains($0) }
    }

    private func stems(_ word: String) -> [String] {
      var result = [word]
      for suffix in ["s", "es", "d", "ed", "ing", "r", "er", "est"] where word.hasSuffix(suffix) {
        let stem = String(word.dropLast(suffix.count))
        result.append(stem)
        if ["ed", "ing", "er", "est"].contains(suffix) {
          result.append(stem + "e")
          if stem.count > 2, stem.last == stem.dropLast().last { result.append(String(stem.dropLast())) }
          if stem.hasSuffix("i") { result.append(stem.dropLast() + "y") }
        }
      }
      if word.hasSuffix("ies") || word.hasSuffix("ied") { result.append(word.dropLast(3) + "y") }
      return result
    }
  }
}
