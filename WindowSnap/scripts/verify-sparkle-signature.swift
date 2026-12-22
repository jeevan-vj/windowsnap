import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let signature = Data(base64Encoded: arguments[2]),
      let publicKey = Data(base64Encoded: arguments[3]) else {
    fputs("Expected a ZIP path, base64 signature and base64 public key.\n", stderr)
    exit(1)
}

do {
    let verifier = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
    let archive = try Data(contentsOf: URL(fileURLWithPath: arguments[1]), options: .mappedIfSafe)
    guard verifier.isValidSignature(signature, for: archive) else {
        fputs("Sparkle ZIP signature failed verification with the app's SUPublicEDKey.\n", stderr)
        exit(1)
    }
} catch {
    fputs("Cannot verify the Sparkle archive: \(error.localizedDescription)\n", stderr)
    exit(1)
}
