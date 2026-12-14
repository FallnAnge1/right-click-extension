import Foundation
import CryptoKit
import Darwin

let fm = FileManager.default
let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".right-click-signing")
let file = dir.appendingPathComponent("ed25519")
let pub = URL(fileURLWithPath:#filePath).deletingLastPathComponent().appendingPathComponent("UpdateKey.txt")
umask(0o077)
if CommandLine.arguments.last == "--init" && !fm.fileExists(atPath:file.path) && !fm.fileExists(atPath:pub.path) {
    try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.write(to:file,options:.withoutOverwriting)
    try key.publicKey.rawRepresentation.base64EncodedData().write(to:pub,options:.withoutOverwriting)
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation:Data(contentsOf:file))
let expected = try Data(contentsOf:pub)
guard expected == key.publicKey.rawRepresentation.base64EncodedData() else { exit(1) }
if CommandLine.arguments.last != "--init" {
    let url = URL(fileURLWithPath:CommandLine.arguments[1])
    var zip = try Data(contentsOf:url)
    guard zip.count >= 22, zip.suffix(22).prefix(4) == Data([80,75,5,6]), zip.suffix(2) == Data([0,0]) else { exit(2) }
    let signature = try key.signature(for:zip).base64EncodedData()
    zip.removeLast(2)
    zip.append(contentsOf:[UInt8(signature.count),0])
    zip.append(signature)
    try zip.write(to:url,options:.atomic)
}
