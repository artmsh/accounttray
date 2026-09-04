import Testing
import Foundation
@testable import AccountTrayCore

@Test func writesWith0600AndBacksUpPrevious() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("af-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let target = dir.appendingPathComponent("auth.json")

    try AtomicFile.write(Data("v1".utf8), to: target)
    let perms = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as! NSNumber
    #expect(perms.int16Value == 0o600)

    try AtomicFile.write(Data("v2".utf8), to: target)
    #expect(try String(contentsOf: target, encoding: .utf8) == "v2")
    let bak = target.appendingPathExtension("bak")
    #expect(try String(contentsOf: bak, encoding: .utf8) == "v1")
}

/// `replaceItemAt` keeps the *original* item's metadata unless told otherwise, so a file that
/// already exists with looser permissions must still come out 0600.
@Test func tightensPermissionsOfAPreexistingLooseFile() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("af-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let target = dir.appendingPathComponent("auth.json")

    try Data("old".utf8).write(to: target)
    try FileManager.default.setAttributes(
        [.posixPermissions: NSNumber(value: Int16(0o644))], ofItemAtPath: target.path)

    try AtomicFile.write(Data("new".utf8), to: target)
    let perms = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as! NSNumber
    #expect(perms.int16Value == 0o600)
    #expect(try String(contentsOf: target, encoding: .utf8) == "new")
}
