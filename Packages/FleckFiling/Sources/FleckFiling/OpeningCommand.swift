/// The filing command that can open a capture ("add this to the …"), shared by the second-topic check and the
/// lead-in resolver. NSRegularExpression patterns for normalized text, with Python's `\b` and `\W` spelled out.
public enum OpeningCommand {
    public static let verb = "(?:add|put|stick|pop|file|move|chuck|drop|save|log|send|bung|note|write|keep)"
    /// "add this to", "this is for", "this one goes in" and the like, ending on a whole word.
    public static let forms = "(?:" + verb + " (?:this|that|it|these|those)(?: one)? (?:in with|in|into|under|on|onto|to|with)"
        + "|this(?: one)?(?:'s| is) for|this(?: one)? (?:goes|belongs) (?:in|into|under|on|with))" + #"(?![\p{L}\p{N}_])"#
    /// What may come before the command for the second-topic check, each with the separators after it.
    public static let checkFillers = fillers("um|uh|er|so|okay|ok|oh|right|hey|yeah|alright|well|and|also|please|can you|could you|let's")
    /// The lead-in resolver's longer list.
    public static let leadInFillers = fillers("um|uh|er|so|okay|ok|oh|right|hmm|well|like|yeah|alright|and|also|anyway|now|just|actually|hey|honestly|listen|please|can you|could you|let's")

    private static func fillers(_ words: String) -> String {
        #"(?:(?:"# + words + #")(?![\p{L}\p{N}_])[^\p{L}\p{N}_]*)*"#
    }
}
