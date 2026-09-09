import Testing
import Foundation
@testable import AccountTrayCore

private func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

/// Known answers computed independently (Python `hashlib.pbkdf2_hmac` / `hmac`), not by this code.
/// A round-trip test alone would pass just as happily against a wrong-but-consistent derivation,
/// and the failure mode of a wrong derivation is a vault that answers "invalid password" forever.
@Test func derivesTheMasterKeyAndPasswordHashBitwardenDoes() throws {
    let master = try BitwardenCrypto.masterKey(password: "correct horse battery staple",
                                               email: "user@example.com", iterations: 600_000)
    #expect(hex(master) == "55dc4a94e4881ffd792d6cb4173d7145756cd95ddc9b2310bb0fc931123c8248")
    #expect(try BitwardenCrypto.passwordHash(masterKey: master, password: "correct horse battery staple")
            == "nfEypS52oCiXbQyehOT45BcIhAJYN/5ltdzSYVXHaWg=")
}

/// The email is the PBKDF2 salt and Bitwarden lowercases it. Getting this wrong logs in fine for
/// anyone who typed their address in lower case and fails for everyone else.
@Test func theSaltIsTheLowercasedEmail() throws {
    let upper = try BitwardenCrypto.masterKey(password: "pw", email: "USER@Example.com", iterations: 1000)
    let lower = try BitwardenCrypto.masterKey(password: "pw", email: "user@example.com", iterations: 1000)
    #expect(upper == lower)
}

/// HKDF-Expand with info "enc"/"mac" — the step that unwraps the account's protected key.
@Test func stretchesTheMasterKeyWithHKDFExpand() throws {
    let master = try BitwardenCrypto.masterKey(password: "correct horse battery staple",
                                               email: "user@example.com", iterations: 600_000)
    let stretched = BitwardenCrypto.stretch(master)
    #expect(hex(stretched.enc) == "93ded3e35b9346cf64c4bdead65723856c45867ef3c3fb28696269fc2444394b")
    #expect(hex(stretched.mac) == "29eaff41674c0bbb38f09f8fde3c77000e040ecc0e109479039c69b65acba1b7")
}

@Test func encStringRoundTripsThroughTheKeyThatWroteIt() throws {
    let key = BitwardenCrypto.VaultKey(enc: BitwardenCrypto.randomBytes(32), mac: BitwardenCrypto.randomBytes(32))
    // A credential envelope, not a word: the pool stores multi-kilobyte JSON, which spans many
    // CBC blocks and would expose an off-by-one in the padding handling that "hello" would not.
    let plain = Data(String(repeating: #"{"tag":"claude","v":{"accessToken":"sk-ant-oat01-xxxx"}}"#, count: 60).utf8)
    let sealed = try BitwardenCrypto.seal(plain, key: key)
    #expect(sealed.hasPrefix("2."))
    #expect(try BitwardenCrypto.open(sealed, key: key) == plain)
}

/// Bytes, not text: `SecretStore` hands around `Data`, and a store that silently mangled a
/// non-UTF-8 payload would corrupt exactly one credential and only on some accounts.
@Test func encStringCarriesArbitraryBytes() throws {
    let key = BitwardenCrypto.VaultKey(enc: BitwardenCrypto.randomBytes(32), mac: BitwardenCrypto.randomBytes(32))
    let plain = Data((0...255).map { UInt8($0) })
    #expect(try BitwardenCrypto.open(try BitwardenCrypto.seal(plain, key: key), key: key) == plain)
}

/// The MAC is checked before anything is decrypted, so a tampered ciphertext is rejected rather
/// than decrypted into rubbish.
@Test func aTamperedEncStringIsRefusedOnTheMAC() throws {
    let key = BitwardenCrypto.VaultKey(enc: BitwardenCrypto.randomBytes(32), mac: BitwardenCrypto.randomBytes(32))
    let sealed = try BitwardenCrypto.seal(Data("secret".utf8), key: key)
    let parts = sealed.dropFirst(2).split(separator: "|")
    var ct = Data(base64Encoded: String(parts[1]))!
    ct[0] ^= 0xFF
    let tampered = "2.\(parts[0])|\(ct.base64EncodedString())|\(parts[2])"
    #expect(throws: BitwardenCrypto.CryptoError.badMAC) { try BitwardenCrypto.open(tampered, key: key) }
}

/// A different vault's key is a wrong key, and must read as one rather than as a malformed item.
@Test func aForeignKeyIsRefused() throws {
    let mine = BitwardenCrypto.VaultKey(enc: BitwardenCrypto.randomBytes(32), mac: BitwardenCrypto.randomBytes(32))
    let theirs = BitwardenCrypto.VaultKey(enc: BitwardenCrypto.randomBytes(32), mac: BitwardenCrypto.randomBytes(32))
    let sealed = try BitwardenCrypto.seal(Data("secret".utf8), key: mine)
    #expect(throws: BitwardenCrypto.CryptoError.badMAC) { try BitwardenCrypto.open(sealed, key: theirs) }
}

@Test func onlyEncStringTypeTwoIsUnderstood() throws {
    let key = BitwardenCrypto.VaultKey(enc: BitwardenCrypto.randomBytes(32), mac: BitwardenCrypto.randomBytes(32))
    #expect(throws: BitwardenCrypto.CryptoError.unsupportedEncType) {
        try BitwardenCrypto.open("0.abc|def", key: key)
    }
    #expect(throws: BitwardenCrypto.CryptoError.malformed) {
        try BitwardenCrypto.open("2.only|two", key: key)
    }
}

/// The bug `bw-api`'s `derive-vault-key` docstring records: the 64 bytes behind the protected key
/// are `enc || mac` already. Stretching them a second time yields a key that decrypts nothing.
@Test func unwrapsTheVaultKeyWithoutStretchingItASecondTime() throws {
    let master = try BitwardenCrypto.masterKey(password: "pw", email: "user@example.com", iterations: 5000)
    let stretched = BitwardenCrypto.stretch(master)
    let symmetric = BitwardenCrypto.randomBytes(64)
    let protectedKey = try BitwardenCrypto.seal(symmetric, key: stretched)

    let vaultKey = try BitwardenCrypto.unwrapVaultKey(protected: protectedKey, stretched: stretched)
    #expect(vaultKey.enc == symmetric.prefix(32))
    #expect(vaultKey.mac == symmetric.suffix(32))
    // And it is usable as-is: an item sealed under it reads back.
    #expect(try BitwardenCrypto.open(try BitwardenCrypto.seal(Data("x".utf8), key: vaultKey), key: vaultKey)
            == Data("x".utf8))
}
