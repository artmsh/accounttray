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

/// The calendar month a spend figure is "month to date" against.
///
/// UTC, always: both admin cost APIs bucket by UTC day, so asking in local time would clip or
/// double-count the edge day depending on where the laptop is.
public enum MonthToDate {
    nonisolated(unsafe) private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// First instant of `now`'s UTC month.
    public static func start(_ now: Date) -> Date {
        let parts = utc.dateComponents([.year, .month], from: now)
        return utc.date(from: parts) ?? now
    }

    nonisolated(unsafe) private static let rfc: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    /// `2026-09-01T00:00:00Z` — the form both Anthropic's and OpenAI's docs use.
    public static func rfc3339(_ date: Date) -> String { rfc.string(from: date) }

    /// Unix seconds, which is what OpenAI's `start_time` takes.
    public static func unixSeconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }

    /// The next UTC midnight at or after `date`.
    ///
    /// Both cost endpoints bucket by UTC day and every documented example passes day-aligned
    /// bounds; a mid-afternoon `ending_at` is at best untested and at worst a 400 — which this
    /// app would then have to read as "the key is not admin-class", the one wrong sentence it must
    /// never put on a row. Rounding up also keeps today's partial day inside the range.
    public static func nextDayStart(_ date: Date) -> Date {
        let dayStart = utc.startOfDay(for: date)
        if dayStart == date { return date }
        return utc.date(byAdding: .day, value: 1, to: dayStart) ?? date
    }
}
