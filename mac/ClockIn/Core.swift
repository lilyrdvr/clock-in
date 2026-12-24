import Foundation

// Plain data and sums. No network and no screen, so Checks.swift can test all of it.

struct Person: Codable, Identifiable, Equatable { let id: String; let name: String }

struct Shift: Codable, Identifiable, Equatable {
    let id: String
    let user: String
    var start: Date
    var end: Date?
    enum CodingKeys: String, CodingKey { case id, user = "user_id", start = "started_at", end = "ended_at" }

    func length(now: Date) -> TimeInterval { max(0, (end ?? now).timeIntervalSince(start)) }
    /// How much of this shift falls between two moments.
    func inside(_ from: Date, _ to: Date, now: Date) -> TimeInterval {
        max(0, min(end ?? now, to).timeIntervalSince(max(start, from)))
    }
}

/// Postgres sends anything from no decimals to six. Keep them all, so an unchanged time stays unchanged.
enum Stamp {
    private static let base: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()
    private static let zoned: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        return f
    }()
    static func read(_ text: String) -> Date? {
        var plain = text, fraction = 0.0
        if let r = text.range(of: #"\.\d+"#, options: .regularExpression) {
            fraction = Double("0" + text[r]) ?? 0
            plain.removeSubrange(r)
        }
        return zoned.date(from: plain)?.addingTimeInterval(fraction)
    }
    static func write(_ date: Date) -> String {
        let micros = (date.timeIntervalSince1970 * 1e6).rounded()
        let whole = (micros / 1e6).rounded(.down)
        return base.string(from: Date(timeIntervalSince1970: whole)) + String(format: ".%06dZ", Int(micros - whole * 1e6))
    }
}

enum Days {
    static var calendar: Calendar { var c = Calendar.current; c.firstWeekday = 2; return c }
    static func start(_ d: Date) -> Date { calendar.startOfDay(for: d) }
    static func add(_ n: Int, _ d: Date) -> Date { calendar.date(byAdding: .day, value: n, to: d)! }
    static func week(_ d: Date) -> Date { let s = start(d); return add(-((calendar.component(.weekday, from: s) + 5) % 7), s) }
    static func weekDays(_ now: Date, offset: Int) -> [Date] { let w = week(now); return (0..<7).map { add(7 * offset + $0, w) } }
    static func monthDays(_ now: Date, offset: Int) -> [Date] {
        let first = calendar.date(byAdding: .month, value: offset, to: calendar.dateInterval(of: .month, for: now)!.start)!
        return calendar.range(of: .day, in: .month, for: first)!.map { add($0 - 1, first) }
    }
}

enum Show {
    static func hours(_ t: TimeInterval) -> String { let m = Int(max(0, t)) / 60; return String(format: "%dh %02dm", m / 60, m % 60) }
    static func clock(_ t: TimeInterval) -> String { let s = Int(max(0, t)); return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
    static func short(_ t: TimeInterval) -> String { let m = Int(max(0, t)) / 60; return String(format: "%d:%02d", m / 60, m % 60) }
    static func brief(_ t: TimeInterval) -> String { t < 3570 ? "\(max(1, Int((t / 60).rounded())))m" : "\(Int((t / 3600).rounded()))h" }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    static func since(_ d: Date, now: Date) -> String {
        d >= Days.start(now) ? time(d) : d.formatted(.dateTime.weekday(.abbreviated)) + " " + time(d)
    }
}

/// Checks a change before it is sent.
enum Check {
    /// The pickers only show minutes. If a neighbouring shift ended at 14:19:33 and you pick 14:19, line them up.
    static func snap(_ start: Date, _ end: Date?, others: [Shift]) -> (Date, Date?) {
        var s = start, e = end
        for o in others {
            if let oe = o.end, oe > s, oe.timeIntervalSince(s) < 60 { s = oe }
            if let x = e, x > o.start, x.timeIntervalSince(o.start) < 60, o.start > s { e = o.start }
        }
        return (s, e)
    }
    static func problem(_ start: Date, _ end: Date?, others: [Shift], now: Date) -> String? {
        if start > now { return "The start is in the future." }
        if let end {
            if end > now.addingTimeInterval(59) { return "The end is in the future." }
            if end <= start { return "The end has to be after the start." }
        }
        if (end ?? now).timeIntervalSince(start) > 24 * 3600 { return "That’s longer than 24 hours." }
        if let o = others.first(where: { $0.start < (end ?? .distantFuture) && ($0.end ?? .distantFuture) > start }) {
            return "Overlaps with \(Show.time(o.start)) – \(o.end.map(Show.time) ?? "now")."
        }
        return nil
    }
}

/// Stops the clock when the Mac stops. Saved to disk on every change, so it survives a dead battery.
struct PowerGuard: Codable, Equatable {
    struct End: Codable, Equatable { let shift: String; let at: Date }
    var shift: String?      // The running shift that was started on this Mac.
    var lastAlive: Date?    // The last moment we know the Mac was on.
    var pending: End?       // An end the server hasn't confirmed yet.
    static let gap: TimeInterval = 180

    mutating func started(_ id: String, now: Date) { shift = id; lastAlive = now }
    mutating func cleared() { shift = nil; lastAlive = nil }
    /// The Mac is going to sleep, shutting down, or the app is quitting.
    mutating func stop(now: Date) {
        guard let shift else { return }
        pending = End(shift: shift, at: now)
        cleared()
    }
    /// Runs often while the Mac is on. A long silence means it was off, even if it never told us.
    mutating func beat(now: Date) {
        guard shift != nil else { return }
        if let last = lastAlive, now.timeIntervalSince(last) > Self.gap { stop(now: last) } else { lastAlive = now }
    }
}
