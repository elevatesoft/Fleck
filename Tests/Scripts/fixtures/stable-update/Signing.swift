import CryptoKit
import Foundation
let arguments = CommandLine.arguments
let secret = URL(fileURLWithPath: arguments[2])
if arguments[1] == "create" {
  let key = Curve25519.Signing.PrivateKey()
  try key.rawRepresentation.write(to: secret, options: .withoutOverwriting)
  print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
  let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: secret))
  print(try key.signature(for: Data(contentsOf: URL(fileURLWithPath: arguments[3]))).base64EncodedString())
}
