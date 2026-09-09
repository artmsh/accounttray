import Foundation
import CryptoKit
import CommonCrypto

/// Bitwarden's wire crypto and nothing else: PBKDF2 to the master key, HKDF-Expand to the pair
/// that unwraps the vault key, and the `EncString` that every encrypted field on the wire is.
///
/// Pure functions of bytes — the caller supplies the password, the key and the IV — so the whole
/// file is testable without a server. `BitwardenVault` owns the protocol; this owns the maths.
///
/// The one bug worth naming, carried over from `bw-api`'s `derive-vault-key` and from
/// switchyard's port of it: the 64 bytes behind the account's protected key are `enc || mac`
/// **already**. Stretching them a second time yields a key that decrypts nothing, silently.
public enum BitwardenCrypto {

    /// The two halves of a Bitwarden symmetric key: AES-256-CBC encryption, HMAC-SHA256 authentication.
    public struct VaultKey: Sendable {
        public let enc: Data
        public let mac: Data
        public init(enc: Data, mac: Data) { self.enc = enc; self.mac = mac }
    }

    public enum CryptoError: Error, Equatable {
        case malformed              // not an EncString, or a truncated one
        case unsupportedEncType     // anything but type 2 (AES-256-CBC + HMAC-SHA256)
        case badMAC                 // wrong key, or a tampered field
        case badPadding
        case pbkdf2Failed
        case cipherFailed
    }

    // MARK: - key derivation

    /// PBKDF2-HMAC-SHA256(password, lowercased email, iterations) -> 32 bytes.
    public static func masterKey(password: String, email: String, iterations: Int) throws -> Data {
        let salt = Data(email.lowercased().trimmingCharacters(in: .whitespaces).utf8)
        return try pbkdf2(password: Data(password.utf8), salt: salt, rounds: iterations, length: 32)
    }

    /// The hash the server is allowed to see: one round of PBKDF2 over the master key, salted with
    /// the password. The master key itself never leaves this process.
    public static func passwordHash(masterKey: Data, password: String) throws -> String {
        try pbkdf2(password: masterKey, salt: Data(password.utf8), rounds: 1, length: 32)
            .base64EncodedString()
    }

    /// HKDF-Expand over the master key, info `"enc"` and `"mac"`. Unwraps the protected vault key
    /// and nothing else — never applied to the vault key it produces.
    public static func stretch(_ masterKey: Data) -> VaultKey {
        let prk = SymmetricKey(data: masterKey)
        func expand(_ info: String) -> Data {
            let out = HKDF<SHA256>.expand(pseudoRandomKey: prk, info: Data(info.utf8), outputByteCount: 32)
            return out.withUnsafeBytes { Data($0) }
        }
        return VaultKey(enc: expand("enc"), mac: expand("mac"))
    }

    /// The account's protected key (`Key` in the token response) unwrapped under the *stretched*
    /// master key. 64 bytes: `enc || mac`, used as they are.
    public static func unwrapVaultKey(protected encString: String, stretched: VaultKey) throws -> VaultKey {
        let plain = try open(encString, key: stretched)
        guard plain.count == 64 else { throw CryptoError.malformed }
        return VaultKey(enc: plain.prefix(32), mac: plain.suffix(32))
    }

    // MARK: - EncString

    /// `2.base64(iv)|base64(ct)|base64(mac)` -> plaintext. The MAC over `iv ++ ct` is verified in
    /// constant time *before* anything is decrypted.
    public static func open(_ text: String, key: VaultKey) throws -> Data {
        guard let dot = text.firstIndex(of: ".") else { throw CryptoError.malformed }
        guard text[text.startIndex..<dot] == "2" else { throw CryptoError.unsupportedEncType }
        let parts = text[text.index(after: dot)...].split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let iv = Data(base64Encoded: String(parts[0])),
              let ct = Data(base64Encoded: String(parts[1])),
              let mac = Data(base64Encoded: String(parts[2])),
              iv.count == 16, mac.count == 32, !ct.isEmpty, ct.count % 16 == 0
        else { throw CryptoError.malformed }

        guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: iv + ct,
                                                     using: SymmetricKey(data: key.mac))
        else { throw CryptoError.badMAC }

        return try aes(operation: CCOperation(kCCDecrypt), input: ct, key: key.enc, iv: iv)
    }

    /// plaintext -> `2.base64(iv)|base64(ct)|base64(mac)`. The IV is the caller's, so a test can
    /// pin it and the round-trip stays a pure function.
    public static func seal(_ plain: Data, key: VaultKey, iv: Data = randomBytes(16)) throws -> String {
        guard iv.count == 16 else { throw CryptoError.malformed }
        let ct = try aes(operation: CCOperation(kCCEncrypt), input: plain, key: key.enc, iv: iv)
        let mac = HMAC<SHA256>.authenticationCode(for: iv + ct, using: SymmetricKey(data: key.mac))
        return "2.\(iv.base64EncodedString())|\(ct.base64EncodedString())|\(Data(mac).base64EncodedString())"
    }

    public static func randomBytes(_ count: Int) -> Data {
        var out = Data(count: count)
        let status = out.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed (\(status))")
        return out
    }

    // MARK: - CommonCrypto (CryptoKit has neither PBKDF2 nor CBC)

    private static func pbkdf2(password: Data, salt: Data, rounds: Int, length: Int) throws -> Data {
        var out = Data(count: length)
        let status: Int32 = out.withUnsafeMutableBytes { outBuf in
            password.withUnsafeBytes { pwBuf in
                salt.withUnsafeBytes { saltBuf in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwBuf.baseAddress!.assumingMemoryBound(to: CChar.self), password.count,
                        saltBuf.baseAddress!.assumingMemoryBound(to: UInt8.self), salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds),
                        outBuf.baseAddress!.assumingMemoryBound(to: UInt8.self), length)
                }
            }
        }
        guard status == kCCSuccess else { throw CryptoError.pbkdf2Failed }
        return out
    }

    private static func aes(operation: CCOperation, input: Data, key: Data, iv: Data) throws -> Data {
        let capacity = input.count + kCCBlockSizeAES128
        var out = Data(count: capacity)
        var moved = 0
        let status: CCCryptorStatus = out.withUnsafeMutableBytes { outBuf in
            input.withUnsafeBytes { inBuf in
                key.withUnsafeBytes { keyBuf in
                    iv.withUnsafeBytes { ivBuf in
                        CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBuf.baseAddress!, key.count, ivBuf.baseAddress!,
                                inBuf.baseAddress!, input.count,
                                outBuf.baseAddress!, capacity, &moved)
                    }
                }
            }
        }
        // A decrypt under the wrong key fails here on the padding check — but the MAC is verified
        // first, so reaching this with bad padding means a malformed item, not a wrong password.
        guard status == kCCSuccess else {
            throw operation == CCOperation(kCCDecrypt) ? CryptoError.badPadding : CryptoError.cipherFailed
        }
        return out.prefix(moved)
    }
}
