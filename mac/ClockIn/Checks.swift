#if DEBUG
import AppKit
import SwiftUI

/// The "Run Checks" scheme runs this instead of the app: it tests the rules and takes pictures with made-up data.
@MainActor
enum Checks {
    static var lines: [String] = []
    static func expect(_ ok: Bool, _ what: String) { lines.append((ok ? "ok    " : "FAIL  ") + what) }

    static func run() {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHECK_OUT"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        rules()
        _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        pictures(out)
        lines.append(lines.contains { $0.hasPrefix("FAIL") } ? "FAILED" : "ALL PASSED")
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    }

    static func rules() {
        let t = Stamp.read("2026-12-24T18:42:34.318499+00:00")!
        expect(Stamp.write(t) == "2026-12-24T18:42:34.318499Z", "times survive a round trip: \(Stamp.write(t))")
        expect(Stamp.read("2026-12-24T18:42:34+00:00") != nil && Stamp.write(Stamp.read("2026-12-24T18:42:34Z")!) == "2026-12-24T18:42:34.000000Z", "whole seconds")
        func s(_ id: String, _ a: Double, _ b: Double?) -> Shift { Shift(id: id, user: "me", start: t.addingTimeInterval(a * 60), end: b.map { t.addingTimeInterval($0 * 60) }) }
        func at(_ m: Double) -> Date { t.addingTimeInterval(m * 60) }

        // The Mac going off.
        var g = PowerGuard(); g.started("a", now: at(0))
        g.beat(now: at(1)); g.beat(now: at(2)); expect(g.shift == "a" && g.pending == nil, "keeps running while the Mac is on")
        var slept = g; slept.stop(now: at(5)); slept.beat(now: at(600)); expect(slept.pending == .init(shift: "a", at: at(5)) && slept.shift == nil, "sleep ends the shift at that moment")
        g.beat(now: at(900)); expect(g.pending == .init(shift: "a", at: at(2)), "a dead battery ends it at the last minute the Mac was on")
        var idle = PowerGuard(); idle.beat(now: at(0)); idle.stop(now: at(9)); expect(idle == PowerGuard(), "a shift started elsewhere is left alone")
        let saved = try! JSONDecoder().decode(PowerGuard.self, from: JSONEncoder().encode(g)); expect(saved.pending?.shift == "a", "survives a restart")

        // Editing.
        let others = [s("x", 0, 60)]
        expect(Check.problem(at(30), at(90), others: others, now: at(200)) != nil, "overlap is caught")
        expect(Check.problem(at(60), at(90), others: others, now: at(200)) == nil, "back to back is fine")
        expect(Check.problem(at(90), at(80), others: [], now: at(200)) != nil, "end before start is caught")
        expect(Check.problem(at(90), at(300), others: [], now: at(200)) != nil, "future is caught")
        expect(Check.problem(at(30), nil, others: others, now: at(200)) != nil, "running shift can't start inside another")
        let (snapped, _) = Check.snap(at(59.5), at(90), others: others); expect(snapped == at(60), "same minute lines up")

        // Across midnight and summer time.
        let day = Days.start(t), late = Shift(id: "n", user: "me", start: day.addingTimeInterval(-3600), end: day.addingTimeInterval(1800))
        expect(late.inside(day, Days.add(1, day), now: t) == 1800, "only today's part of a night shift counts")
        expect(Days.weekDays(t, offset: 0).count == 7 && Days.calendar.component(.weekday, from: Days.week(t)) == 2, "weeks start on Monday")
        expect(Days.monthDays(t, offset: -10).count == 28, "February 2026 has 28 days")
    }

    static func pictures(_ out: URL) {
        let now = Date(), day = Days.start(now)
        let people = [Person(id: "me", name: "Lily"), Person(id: "iv", name: "Ivan")]
        var list: [Shift] = []
        for d in 1..<20 where d % 6 != 5 {
            let base = Days.add(-d, day).addingTimeInterval(9 * 3600)
            list.append(Shift(id: "m\(d)", user: "me", start: base.addingTimeInterval(Double(d % 3) * 1500), end: base.addingTimeInterval(Double(3 + d % 5) * 3600)))
            if d % 2 == 0 { list.append(Shift(id: "i\(d)", user: "iv", start: base, end: base.addingTimeInterval(Double(4 + d % 4) * 3500))) }
        }
        let early = max(day, now.addingTimeInterval(-5 * 3600)), mid = now.addingTimeInterval(-1.4 * 3600)
        if early < mid { list.append(Shift(id: "t", user: "me", start: early, end: mid.addingTimeInterval(-1200))) }
        let done = list, open = Shift(id: "o", user: "me", start: max(day, mid), end: nil)

        func shot(_ name: String, dark: Bool = false, _ set: (Model) -> Void) {
            let m = Model(client: nil); m.demo(people: people, shifts: done + [open]); set(m)
            save(MainView(model: m).background(Color.back), out.appendingPathComponent(name + ".png"), dark)
        }
        shot("today") { _ in }
        shot("today-dark", dark: true) { $0.notice = .deleted(done[0]) }
        shot("off") { $0.demo(people: people, shifts: done + [Shift(id: "io", user: "iv", start: now.addingTimeInterval(-4000), end: nil)]); $0.notice = .slept(done[0]) }
        shot("week") { $0.demo(tab: .week) }
        shot("month-dark", dark: true) { $0.demo(tab: .month) }
        shot("edit") { $0.edit(done[0]) }
        shot("earlier-dark", dark: true) { $0.earlier() }
        shot("login") { $0.me = nil }
        let m = Model(client: nil); m.demo(people: people, shifts: done + [open])
        let shut = Notch.State(), wide = Notch.State(); wide.open = true
        save(NotchView(model: m, state: shut).frame(width: 420, height: 60).background(Color.gray), out.appendingPathComponent("notch.png"), true)
        save(NotchView(model: m, state: wide).frame(width: 420, height: 720).background(Color.gray), out.appendingPathComponent("notch-open.png"), true)
    }

    static func save<V: View>(_ view: V, _ url: URL, _ dark: Bool) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 340, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        for _ in 0..<3 { window.setContentSize(host.fittingSize); RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return expect(false, "picture \(url.lastPathComponent)") }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
#endif
