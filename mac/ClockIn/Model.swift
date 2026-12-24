import SwiftUI

/// What the edit screen is working on.
struct Draft: Equatable {
    enum Kind { case add, edit, earlier }
    var kind: Kind
    var original: Shift?
    var start: Date
    var end: Date?      // nil means still working
}

enum Notice: Equatable {
    case deleted(Shift), slept(Shift), changed(Shift)
    var text: String {
        switch self {
        case .deleted: "Entry deleted"
        case .changed: "Changes saved"
        case .slept(let s): "Clocked out automatically at \(Show.time(s.end ?? s.start))"
        }
    }
    var action: String { if case .slept = self { "Keep going" } else { "Undo" } }
}

@MainActor
final class Model: ObservableObject {
    enum Tab: String, CaseIterable { case today = "Today", week = "Week", month = "Month" }

    @Published var me: String?
    @Published private(set) var people: [Person] = []
    @Published private(set) var shifts: [Shift] = []
    @Published private(set) var past: [Shift]?
    @Published private(set) var loaded = false
    @Published private(set) var online = true
    @Published private(set) var busy = false
    @Published var message = ""
    @Published var tab: Tab = .today
    @Published private(set) var offset = 0
    @Published var picked: Date?
    @Published var draft: Draft?
    @Published var notice: Notice?
    @Published var goal: Double { didSet { UserDefaults.standard.set(goal, forKey: "goalHours") } }

    let client: Client?
    private var live: Live?
    private var poll: Timer?
    private var guarding: PowerGuard { didSet { if client != nil { UserDefaults.standard.set(try? JSONEncoder().encode(guarding), forKey: "powerGuard") } } }
    var changed: () -> Void = {}    // The menu bar and notch redraw on this.

    init(client: Client?) {
        self.client = client
        let g = UserDefaults.standard.double(forKey: "goalHours")
        goal = g > 0 ? g : 8
        guarding = client == nil ? PowerGuard() : UserDefaults.standard.data(forKey: "powerGuard").flatMap { try? JSONDecoder().decode(PowerGuard.self, from: $0) } ?? PowerGuard()
        guarding.beat(now: Date()) // Was the Mac off since last time?
    }

    func start() async {
        guard let client else { return }
        me = await client.session?.user
        live = Live(client)
        listen()
        poll = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.guarding.beat(now: Date()); await self?.refresh() }
        }
        await refresh()
    }
    private func listen() {
        guard me != nil else { live?.stop(); return }
        live?.start { [weak self] in await self?.refresh() }
    }

    // MARK: The Mac turning off and on

    /// Save the end on this Mac first, then try to send it. If there is no time or no internet, it goes out on the next start.
    func macStopping() {
        guarding.stop(now: Date())
        guard let client, let end = guarding.pending else { return }
        let sent = DispatchSemaphore(value: 0)
        Task.detached { _ = try? await client.end(end); sent.signal() }
        _ = sent.wait(timeout: .now() + 3)
    }
    func macWoke() {
        guarding.beat(now: Date())
        Task { for wait in [0, 3, 6] { try? await Task.sleep(for: .seconds(wait)); await refresh(); if online { break } } }
    }
    private func sendPending() async throws {
        guard let client, let p = guarding.pending else { return }
        _ = try await client.end(p)
        if guarding.pending == p { guarding.pending = nil; sleptShift = p }
    }
    private var sleptShift: PowerGuard.End?

    // MARK: Loading

    func refresh() async {
        guard let client, let who = me else { return }
        do {
            do { try await sendPending() } catch let e as ServerError where e.status != 401 && (400..<500).contains(e.status) { guarding.pending = nil }
            let since = Stamp.write(Days.week(Date()))
            async let p = client.get("/rest/v1/profiles?select=id,name&order=created_at", as: [Person].self)
            async let s = client.get("/rest/v1/shifts?select=id,user_id,started_at,ended_at&or=(ended_at.is.null,ended_at.gte.\(since))&order=started_at", as: [Shift].self)
            let (np, ns) = try await (p, s)
            guard me == who else { return }
            people = np; shifts = ns; loaded = true; online = true
            if let g = guarding.shift, !ns.contains(where: { $0.id == g && $0.end == nil }) { guarding.cleared() }
            if let e = sleptShift { sleptShift = nil; if let x = ns.first(where: { $0.id == e.shift && $0.end != nil }), openShift == nil { notice = .slept(x) } }
            if tab != .today { await loadPeriod() }
        } catch let e as ServerError where e.status == 401 { signedOut("Please log in again.") }
        catch is CancellationError {}
        catch { online = false }
        changed()
    }

    func go(_ to: Tab, _ by: Int = 0) {
        tab = to; offset = min(0, by); past = nil; picked = nil; message = ""
        if to != .today { Task { await loadPeriod() } }
    }
    var period: [Date] { tab == .month ? Days.monthDays(Date(), offset: offset) : Days.weekDays(Date(), offset: offset) }
    private func loadPeriod() async {
        guard let client else { return }
        let want = (tab, offset), days = period
        let from = Stamp.write(days[0]), to = Stamp.write(Days.add(1, days.last!))
        do {
            let got = try await client.get("/rest/v1/shifts?select=id,user_id,started_at,ended_at&or=(ended_at.is.null,ended_at.gte.\(from))&started_at=lt.\(to)&order=started_at", as: [Shift].self)
            if want == (tab, offset) { past = got }
        } catch { if want == (tab, offset), past == nil { message = "Couldn’t load that. Try again." } }
    }

    // MARK: Reading

    /// A shift that ended while there was no internet already counts as ended here.
    private func settled(_ s: Shift) -> Shift {
        guard s.end == nil, let p = guarding.pending, p.shift == s.id else { return s }
        var x = s; x.end = max(s.start, p.at); return x
    }
    var known: [Shift] { shifts.map(settled) }
    var visible: [Shift]? { tab == .today ? known : past?.map(settled) }
    func open(_ user: String) -> Shift? { known.first { $0.user == user && $0.end == nil } }
    var openShift: Shift? { me.flatMap(open) }
    func worked(_ user: String, from: Date, to: Date = .distantFuture, in list: [Shift]? = nil, now: Date) -> TimeInterval {
        (list ?? known).filter { $0.user == user }.reduce(0) { $0 + $1.inside(from, to, now: now) }
    }
    var sorted: [Person] { people.sorted { a, b in a.id == me && b.id != me } }
    func name(_ p: Person) -> String { p.id == me ? "You" : p.name }
    func tint(_ id: String?) -> Tint { Tint.all[(people.firstIndex { $0.id == id } ?? 0) % Tint.all.count] }
    var status: String { !loaded ? "Loading…" : online ? "" : "Offline. Retrying…" }

    // MARK: Changing

    private func act(_ work: @escaping (Client) async throws -> Void) {
        guard let client, !busy else { return }
        busy = true; message = ""
        Task {
            do { try await work(client); await refresh() }
            catch let e as ServerError { if e.status == 401 { signedOut(e.message) } else { message = e.message } }
            catch { message = "No connection, so nothing was saved. Try again." }
            busy = false; changed()
        }
    }
    func toggle() {
        notice = nil
        if let open = openShift {
            act { c in
                _ = try await c.end(.init(shift: open.id, at: Date()))
                self.guarding.cleared()
            }
        } else {
            act { c in
                try await self.sendPending(); self.sleptShift = nil
                if let id = try await c.save(id: nil, start: Date(), end: nil) { self.guarding.started(id, now: Date()) }
            }
        }
    }
    func edit(_ s: Shift) { guard s.user == me else { return }; message = ""; draft = Draft(kind: .edit, original: s, start: s.start, end: s.end) }
    func add(on day: Date? = nil) {
        message = ""
        let now = Date(), end: Date
        if let day, !Days.calendar.isDate(day, inSameDayAs: now) { end = day.addingTimeInterval(17 * 3600) }
        else { end = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300).rounded(.down) * 300) }
        draft = Draft(kind: .add, original: nil, start: end.addingTimeInterval(-3600), end: end)
    }
    /// Forgot to press Clock in: works whether or not the clock is running now.
    func earlier() {
        message = ""
        if let open = openShift { draft = Draft(kind: .earlier, original: open, start: open.start, end: nil) }
        else { draft = Draft(kind: .earlier, original: nil, start: Date().addingTimeInterval(-1800), end: nil) }
    }
    private func others(_ d: Draft) -> [Shift] {
        var seen = Set<String>()
        return (known + (past ?? []).map(settled)).filter { $0.user == me && $0.id != d.original?.id && seen.insert($0.id).inserted }
    }
    func problem(_ d: Draft) -> String? {
        let (s, e) = Check.snap(d.start, d.end, others: others(d))
        return Check.problem(s, e, others: others(d), now: Date())
    }
    func saveDraft() {
        guard let d = draft, problem(d) == nil else { return }
        let (s, e) = Check.snap(d.start, d.end, others: others(d))
        act { c in
            try await self.sendPending()
            let id = try await c.save(id: d.original?.id, start: s, end: e)
            if e == nil, let id { if d.original == nil || self.guarding.shift == id { self.guarding.started(id, now: Date()) } }
            self.notice = d.original.map { .changed($0) }
            self.draft = nil
        }
    }
    func deleteDraft() {
        guard let s = draft?.original else { return }
        act { c in
            try await c.rpc("delete_shift", Client.json(["p_id": s.id]))
            if self.guarding.shift == s.id { self.guarding.cleared() }
            self.notice = .deleted(s); self.draft = nil
        }
    }
    func undo() {
        guard let n = notice else { return }
        act { c in
            switch n {
            case .deleted(let s):
                let id = try await c.save(id: nil, start: s.start, end: s.end)
                if s.end == nil, let id { self.guarding.started(id, now: Date()) }
            case .changed(let s): _ = try await c.save(id: s.id, start: s.start, end: s.end)
            case .slept(let s): if let id = try await c.save(id: s.id, start: s.start, end: nil) { self.guarding.started(id, now: Date()) }
            }
            self.notice = nil
        }
    }

    // MARK: Account

    func logIn(email: String, password: String, name: String?, code: String) {
        guard let client, !busy else { return }
        busy = true; message = ""
        Task {
            do {
                let mail = email.trimmingCharacters(in: .whitespaces)
                if let name { try await client.signUp(email: mail, password: password, name: name, code: code) }
                else { try await client.logIn(email: mail, password: password) }
                me = await client.session?.user
                listen(); await refresh()
            } catch let e as ServerError { message = e.message }
            catch { message = "No connection. Try again." }
            busy = false; changed()
        }
    }
    func logOut() { signedOut(""); Task { await client?.logOut() } }
    private func signedOut(_ text: String) {
        me = nil; people = []; shifts = []; past = nil; loaded = false; draft = nil; notice = nil; tab = .today; offset = 0; message = text
        listen(); changed()
    }

    #if DEBUG
    func demo(people: [Person], shifts: [Shift]) { me = people[0].id; self.people = people; self.shifts = shifts; past = shifts; loaded = true }
    func demo(tab: Tab) { self.tab = tab; past = shifts }
    #endif
}
