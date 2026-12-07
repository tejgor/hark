// EdDSA (ed25519) helpers for the Sparkle release steps, using CryptoKit so
// nothing beyond Xcode is needed (the system LibreSSL has no ed25519).
//
//   swift scripts/lib/ed25519.swift verify <file> <signature-base64> <public-key-base64>
//       Exit 0 if the signature over the file is valid for the public key.
//       sparkle-appcast.sh uses it to check the appcast entry against the
//       SUPublicEDKey baked into the app, so a key mix-up can't ship.
//   swift scripts/lib/ed25519.swift keygen <private-key-file>
//       Writes a throwaway key in Sparkle's key-file format (base64 of the
//       32-byte seed, as `generate_keys -x` exports) and prints its public
//       key. For local update tests only; real releases use the keychain key.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let args = CommandLine.arguments.dropFirst()
switch args.first {
case "verify":
    let a = Array(args.dropFirst())
    guard a.count == 3 else { fail("usage: verify <file> <signature-base64> <public-key-base64>") }
    guard let sig = Data(base64Encoded: a[1]) else { fail("signature is not base64") }
    guard let raw = Data(base64Encoded: a[2]), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
    else { fail("public key is not a base64 ed25519 key") }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: a[0]), options: .mappedIfSafe)
    else { fail("cannot read \(a[0])") }
    exit(key.isValidSignature(sig, for: data) ? 0 : 1)
case "keygen":
    let a = Array(args.dropFirst())
    guard a.count == 1 else { fail("usage: keygen <private-key-file>") }
    let key = Curve25519.Signing.PrivateKey()
    let url = URL(fileURLWithPath: a[0])
    guard !FileManager.default.fileExists(atPath: url.path) else { fail("\(a[0]) already exists") }
    do {
        try Data(key.rawRepresentation.base64EncodedString().utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    } catch { fail("cannot write \(a[0]): \(error)") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
default:
    fail("usage: ed25519.swift verify <file> <sig> <pubkey> | keygen <private-key-file>")
}
