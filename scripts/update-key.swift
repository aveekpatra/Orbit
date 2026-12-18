// Signs Orbit update manifests with Ed25519. The private key never leaves this Mac.
//
//   swift scripts/update-key.swift keygen
//       makes ~/.config/orbit/update-key and prints the public key for Updater.swift
//   swift scripts/update-key.swift sign <version> <asset> <size> <sha256>
//       prints the base64 signature of the manifest fields
//
// The signed message is "orbit-update\n<version>\n<asset>\n<size>\n<sha256>\n".
import CryptoKit
import Foundation

let keyURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/orbit/update-key")
let args = Array(CommandLine.arguments.dropFirst())

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

switch args.first {
case "keygen":
    if FileManager.default.fileExists(atPath: keyURL.path) { fail("\(keyURL.path) already exists. Not replacing it.") }
    let key = Curve25519.Signing.PrivateKey()
    try FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data((key.rawRepresentation.base64EncodedString() + "\n").utf8).write(to: keyURL)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "public":
    guard let text = try? String(contentsOf: keyURL, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("No key at \(keyURL.path).") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard args.count == 5 else { fail("usage: update-key.swift sign <version> <asset> <size> <sha256>") }
    guard let text = try? String(contentsOf: keyURL, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("No key at \(keyURL.path).") }
    let message = "orbit-update\n\(args[1])\n\(args[2])\n\(args[3])\n\(args[4])\n"
    let signature = try key.signature(for: Data(message.utf8))
    print(signature.base64EncodedString())
default:
    fail("usage: update-key.swift keygen | public | sign <version> <asset> <size> <sha256>")
}
