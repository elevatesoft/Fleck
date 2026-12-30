public struct RGBHex: Equatable, Sendable {
    public let value: String

    public init?(_ string: String) {
        let digits = string.first == "#" ? string.dropFirst() : string[...]
        guard digits.utf8.count == 6,
              digits.utf8.allSatisfy({ (48...57).contains($0)
                  || (65...70).contains($0) || (97...102).contains($0) })
        else { return nil }

        value = "#" + digits.uppercased()
    }
}
