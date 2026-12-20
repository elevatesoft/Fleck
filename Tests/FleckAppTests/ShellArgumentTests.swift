#if os(macOS)
  import Testing

  @testable import FleckApp

  @Suite
  struct ShellArgumentTests {
    @Test(arguments: ["abc", "a_b-c.d/e", "user@host:path", "50%+1=2,3", "ABC123"])
    func safeValuesAreLeftUnquoted(value: String) {
      #expect(ShellArgument.encode(value) == value)
    }

    @Test(arguments: [
      ("$$", "'$$'"),
      ("$", "'$'"),
      ("**", "'**'"),
      ("; ;", "'; ;'"),
      ("a b", "'a b'"),
      ("a$b", "'a$b'"),
      ("`id`", "'`id`'"),
      ("it's", "'it'\\''s'"),
    ])
    func unsafeValuesAreQuoted(value: String, expected: String) {
      #expect(ShellArgument.encode(value) == expected)
    }
  }
#endif
