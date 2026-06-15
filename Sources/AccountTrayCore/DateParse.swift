import Foundation

public enum DateParse {
    nonisolated(unsafe) private static let withFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Parse ISO-8601 with or without fractional seconds. Returns nil on failure.
    public static func iso(_ s: String) -> Date? {
        withFrac.date(from: s) ?? plain.date(from: s)
    }
}
