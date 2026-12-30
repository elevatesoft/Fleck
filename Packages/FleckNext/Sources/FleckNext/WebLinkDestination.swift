import Darwin
import Foundation

public struct WebLinkDestination: Equatable, Sendable {
    public let url: URL

    private static let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
    private static let addressTailAllowed = CharacterSet.urlQueryAllowed.union(CharacterSet(charactersIn: "%"))

    public init?(_ string: String) {
        guard string.rangeOfCharacter(from: Self.forbidden) == nil,
              Self.hasValidPercentEscapes(string),
              let address = Self.encodingAddressTail(string),
              let components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, Self.isValidHost(host),
              components.user == nil, components.password == nil,
              let url = components.url
        else { return nil }

        if components.rangeOfPort != nil {
            guard let port = components.port, (1...65535).contains(port) else { return nil }
        }

        self.url = url
    }

    private static func encodingAddressTail(_ string: String) -> String? {
        guard let separator = string.range(of: "://") else { return nil }
        let scalars = string.unicodeScalars
        guard let tail = scalars[separator.upperBound...].firstIndex(where: {
            $0 == "/" || $0 == "?" || $0 == "#"
        }) else { return string }

        let parts = scalars[tail...].split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let pathAndQuery = String(parts[0]).addingPercentEncoding(withAllowedCharacters: Self.addressTailAllowed)
        else { return nil }
        let address = String(scalars[..<tail]) + pathAndQuery
        guard parts.count == 2 else { return address }
        guard let fragment = String(parts[1]).addingPercentEncoding(withAllowedCharacters: Self.addressTailAllowed)
        else { return nil }
        return address + "#" + fragment
    }

    private static func hasValidPercentEscapes(_ string: String) -> Bool {
        var bytes = string.utf8.makeIterator()
        func isHex(_ byte: UInt8) -> Bool {
            (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
        }

        while let byte = bytes.next() {
            if byte == 37 {
                guard let first = bytes.next(), let second = bytes.next(),
                      isHex(first), isHex(second)
                else { return false }
            }
        }
        return true
    }

    private static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.rangeOfCharacter(from: Self.forbidden) == nil else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") {
            var parsed = in6_addr()
            return String(host.dropFirst().dropLast()).withCString {
                inet_pton(AF_INET6, $0, &parsed) == 1
            }
        }

        let lettersAndNumbers = CharacterSet.alphanumerics
        let labels = host.hasSuffix(".") ? host.dropLast() : host[...]
        guard !labels.isEmpty else { return false }
        func isLabelCharacter(_ scalar: Unicode.Scalar) -> Bool {
            lettersAndNumbers.contains(scalar) || scalar == "_"
        }
        return labels.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            guard label.utf8.count <= 63,
                  let first = label.unicodeScalars.first,
                  let last = label.unicodeScalars.last,
                  isLabelCharacter(first), isLabelCharacter(last)
            else { return false }
            return label.unicodeScalars.allSatisfy { isLabelCharacter($0) || $0 == "-" }
        }
    }
}
