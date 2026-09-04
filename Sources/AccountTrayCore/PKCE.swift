import Foundation
import CryptoKit

public enum PKCE {
    public static func verifier() -> String { randomHex(32) }
    public static func state() -> String { randomHex(16) }

    public static func challenge(_ verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Fails closed: a `SecRandomCopyBytes` error must never leave the all-zero seed buffer in
    /// place, which would hand out a fully predictable verifier/state. `arc4random_buf` is the
    /// same system CSPRNG and has no failure mode, so it is the fallback.
    private static func randomHex(_ bytes: Int) -> String {
        var b = [UInt8](repeating: 0, count: bytes)
        let status = b.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!)
        }
        if status != errSecSuccess {
            b.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, bytes) }
        }
        return b.map { String(format: "%02x", $0) }.joined()
    }
}
