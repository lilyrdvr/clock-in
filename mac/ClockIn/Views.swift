import SwiftUI

/// Everything inside the menu bar window and the open notch.
struct MainView: View {
    @ObservedObject var model: Model
    var body: some View {
        Group {
            if model.me == nil { LoginView(model: model) }
            else if model.draft != nil { EditorView(model: model) }
            else { HomeView(model: model) }
        }
        .padding(14).frame(width: 340).foregroundStyle(Color.ink)
        .font(.system(size: 13))
        .animation(.spring(duration: 0.3), value: model.draft == nil)
    }
}

struct HomeView: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(Model.Tab.allCases, id: \.self) { t in
                    Button { model.go(t) } label: {
                        Text(t.rawValue).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(model.tab == t ? Color.ink : .soft)
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(model.tab == t ? Color.card : .clear, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(model.tab == t ? .isSelected : [])
                }
                Spacer()
                if !model.status.isEmpty { Text(model.status).font(.system(size: 11)).foregroundStyle(Color.soft) }
                OptionsMenu(model: model)
            }
            if model.tab == .today { TodayView(model: model) } else { PeriodView(model: model) }
            if !model.message.isEmpty { Text(model.message).foregroundStyle(Color.warn).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
}

struct OptionsMenu: View {
    @ObservedObject var model: Model
    @AppStorage("inNotch") private var inNotch = true
    var body: some View {
        Menu {
            Picker("Daily goal", selection: $model.goal) { ForEach([2.0, 4, 5, 6, 7, 8, 9, 10], id: \.self) { Text("\(Int($0)) hours").tag($0) } }
            if Notch.screen != nil { Toggle("Show in the Notch", isOn: $inNotch) }
            Toggle("Open at Login", isOn: Binding(get: { LoginItem.on }, set: { on in
                if !LoginItem.set(on) { model.message = "Couldn’t change that. Move Clock In to Applications first." }
            }))
            Divider()
            Button("Log Out") { model.logOut() }
            Button(model.openShift == nil ? "Quit Clock In" : "Clock Out and Quit") { NSApp.terminate(nil) }
        } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.soft) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 28, height: 26).accessibilityLabel("Options")
    }
}

struct TodayView: View {
    @ObservedObject var model: Model
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in content(t.date) }
    }
    private func content(_ now: Date) -> some View {
        let me = model.me ?? "", open = model.openShift, tint = model.tint(me), day = Days.start(now)
        let today = model.worked(me, from: day, now: now), goal = model.goal * 3600
        let mine = model.known.filter { $0.user == me && ($0.end ?? now) > day }.reversed()
        return VStack(spacing: 12) {
            if let n = model.notice { NoticeView(model: model, notice: n) }
            VStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.track, lineWidth: 13)
                    Circle().trim(from: 0, to: min(1, today / goal))
                        .stroke(AngularGradient(colors: [tint.from, tint.to, tint.from], center: .center), style: StrokeStyle(lineWidth: 13, lineCap: .round))
                        .rotationEffect(.degrees(-90)).animation(.easeInOut(duration: 0.6), value: Int(today / 60))
                    VStack(spacing: 3) {
                        HStack(spacing: 5) {
                            if open != nil { Pulse(color: tint.to) }
                            Text(open != nil ? "Working" : "Today").font(.system(size: 12, weight: .semibold)).foregroundStyle(open != nil ? tint.ink : .soft)
                        }
                        Text(open.map { Show.clock($0.length(now: now)) } ?? Show.hours(today))
                            .font(.system(size: 31, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                        Text(open != nil ? "\(Show.hours(today)) today" : today >= goal ? "Goal reached" : "of \(Int(model.goal))h").font(.system(size: 12)).foregroundStyle(Color.soft)
                    }
                }.frame(width: 176, height: 176).padding(.top, 8)
                Button(open == nil ? "Clock in" : "Clock out") { model.toggle() }
                    .buttonStyle(BigButton(tint: tint, filled: open == nil)).disabled(!model.loaded || model.busy)
                HStack(spacing: 4) {
                    Button { model.earlier() } label: { Text(open.map { "Since \(Show.since($0.start, now: now)). Started earlier?" } ?? "Started earlier?") }
                    if open == nil { Button("Add hours") { model.add() } }
                }.buttonStyle(SoftButton()).disabled(!model.loaded).padding(.top, -6)
            }.frame(maxWidth: .infinity).card()

            if let open, open.length(now: now) > 10 * 3600 {
                HStack { Text("Forgot to clock out?").fontWeight(.medium); Spacer(); Button("Set end") { model.edit(open); model.draft?.end = Date() }.buttonStyle(SoftButton(color: tint.ink)) }.card(10)
            }

            VStack(spacing: 10) {
                HStack { Spacer(); Text("Today").frame(width: 62, alignment: .trailing); Text("Week").frame(width: 62, alignment: .trailing) }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.soft)
                ForEach(model.sorted) { p in
                    let s = model.open(p.id)
                    HStack(spacing: 10) {
                        Avatar(name: p.name, tint: model.tint(p.id), working: s != nil)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.name(p)).fontWeight(.semibold).lineLimit(1)
                            Text(s.map { "Since " + Show.since($0.start, now: now) } ?? "Off").font(.system(size: 11)).foregroundStyle(Color.soft)
                        }
                        Spacer(minLength: 0)
                        Text(Show.hours(model.worked(p.id, from: day, now: now))).fontWeight(.medium).frame(width: 62, alignment: .trailing)
                        Text(Show.hours(model.worked(p.id, from: Days.week(now), now: now))).foregroundStyle(Color.soft).frame(width: 62, alignment: .trailing)
                    }.monospacedDigit().accessibilityElement(children: .combine)
                }
            }.card()

            if !mine.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your entries").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.soft).padding(.horizontal, 8).padding(.bottom, 2)
                    Tall(limit: 132) { VStack(spacing: 0) { ForEach(Array(mine)) { EntryRow(model: model, shift: $0, now: now) } } }
                }.card(8)
            }
        }
    }
}

struct Pulse: View {
    let color: Color
    @State private var big = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .background { Circle().fill(color.opacity(0.35)).scaleEffect(big ? 2.3 : 1).opacity(big ? 0 : 1) }
            .onAppear { if !still { withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { big = true } } }
    }
}

struct Avatar: View {
    let name: String, tint: Tint, working: Bool
    var body: some View {
        Text(name.prefix(1).uppercased()).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white)
            .frame(width: 30, height: 30).background(tint.gradient, in: Circle())
            .overlay(alignment: .bottomTrailing) { if working { Circle().fill(Color(light: 0x27B36A, dark: 0x3DD483)).frame(width: 9, height: 9).padding(2).background(Color.card, in: Circle()).offset(x: 3, y: 3) } }
            .accessibilityHidden(true)
    }
}

struct NoticeView: View {
    @ObservedObject var model: Model
    let notice: Notice
    var body: some View {
        HStack(spacing: 6) {
            Text(notice.text).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(notice.action) { model.undo() }.buttonStyle(SoftButton(color: model.tint(model.me).ink)).fixedSize()
            Button { model.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.soft).frame(width: 20, height: 20) }.buttonStyle(.plain).accessibilityLabel("Dismiss")
        }.card(10)
    }
}

/// Click your own entry to change it.
struct EntryRow: View {
    @ObservedObject var model: Model
    let shift: Shift, now: Date
    var showName = false
    @State private var over = false
    var body: some View {
        let mine = shift.user == model.me
        Button { model.edit(shift) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(model.tint(shift.user).gradient).frame(width: 4, height: 18)
                if showName { Text(model.people.first { $0.id == shift.user }.map(model.name) ?? "").fontWeight(.medium).lineLimit(1).frame(width: 44, alignment: .leading) }
                Text("\(Show.time(shift.start)) – \(shift.end.map(Show.time) ?? "now")").lineLimit(1)
                Spacer(minLength: 0)
                Text(Show.hours(shift.length(now: now))).foregroundStyle(Color.soft)
                Image(systemName: "pencil").font(.system(size: 11, weight: .semibold)).foregroundStyle(over ? Color.ink : .soft).opacity(mine ? 1 : 0)
            }.monospacedDigit().padding(.horizontal, 8).frame(height: 32)
                .background(Color.track.opacity(over && mine ? 0.7 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!mine).onHover { over = $0 }.help(mine ? "Edit or delete" : "")
    }
}

/// Grows with its content, then scrolls.
struct Tall<Content: View>: View {
    let limit: CGFloat
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0
    var body: some View {
        ScrollView { content.background { GeometryReader { g in Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { _, h in height = h } } } }
            .scrollIndicators(height > limit ? .automatic : .hidden).frame(height: min(limit, max(height, 1)))
    }
}

struct PeriodView: View {
    @ObservedObject var model: Model
    var body: some View { TimelineView(.periodic(from: .now, by: 30)) { t in content(t.date) } }

    private func content(_ now: Date) -> some View {
        let days = model.period, list = model.visible ?? [], month = model.tab == .month
        return VStack(spacing: 12) {
            VStack(spacing: 14) {
                HStack(spacing: 2) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(days, month)).font(.system(size: 17, weight: .bold, design: .rounded))
                        if model.offset > -2 { Text((model.offset == 0 ? "This " : "Last ") + model.tab.rawValue.lowercased()).font(.system(size: 11)).foregroundStyle(Color.soft) }
                    }
                    Spacer()
                    Button { model.go(model.tab, model.offset - 1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous")
                    Button { model.go(model.tab, model.offset + 1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next").disabled(model.offset == 0).opacity(model.offset == 0 ? 0.3 : 1)
                }.buttonStyle(SoftButton())
                HStack(spacing: 24) {
                    ForEach(model.sorted) { p in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) { Circle().fill(model.tint(p.id).gradient).frame(width: 8, height: 8); Text(model.name(p)).font(.system(size: 11)).foregroundStyle(Color.soft) }
                            Text(model.visible == nil ? "–" : Show.hours(model.worked(p.id, from: days[0], to: Days.add(1, days.last!), in: list, now: now))).font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                        }
                    }
                    Spacer()
                }
                if month { grid(days, list, now) } else { bars(days, list, now) }
            }.card()
            log(days, list, now)
        }
    }
    private func title(_ days: [Date], _ month: Bool) -> String {
        if month { return days[0].formatted(.dateTime.month(.wide).year()) }
        return "\(days[0].formatted(.dateTime.month(.abbreviated).day())) – \(days[6].formatted(.dateTime.month(.abbreviated).day()))"
    }
    private func bars(_ days: [Date], _ list: [Shift], _ now: Date) -> some View {
        let sums = days.map { d in model.sorted.map { model.worked($0.id, from: d, to: Days.add(1, d), in: list, now: now) } }
        let top = max(4 * 3600, sums.flatMap { $0 }.max() ?? 0)
        return HStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                dayButton(d) {
                    VStack(spacing: 5) {
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(Array(model.sorted.enumerated()), id: \.offset) { j, p in
                                Capsule().fill(sums[i][j] > 0 ? AnyShapeStyle(model.tint(p.id).gradient) : AnyShapeStyle(Color.track)).frame(width: 9, height: max(5, 88 * sums[i][j] / top))
                            }
                        }.frame(height: 90, alignment: .bottom)
                        Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11)).foregroundStyle(Color.soft)
                        number(d, now)
                    }.padding(.vertical, 6).frame(maxWidth: .infinity)
                }.help(tip(d, sums[i]))
            }
        }
    }
    private func grid(_ days: [Date], _ list: [Shift], _ now: Date) -> some View {
        let lead = (Days.calendar.component(.weekday, from: days[0]) + 5) % 7
        let cells: [Date?] = Array(repeating: nil, count: lead) + days.map { $0 }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
            ForEach(Array(Days.weekDays(now, offset: 0).enumerated()), id: \.offset) { _, d in Text(d.formatted(.dateTime.weekday(.narrow))).font(.system(size: 11)).foregroundStyle(Color.soft) }
            ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                if let d = day {
                    let sums = model.sorted.map { model.worked($0.id, from: d, to: Days.add(1, d), in: list, now: now) }
                    dayButton(d) {
                        VStack(spacing: 1) {
                            number(d, now)
                            ForEach(Array(model.sorted.enumerated()), id: \.offset) { j, p in
                                Text(sums[j] >= 30 ? Show.brief(sums[j]) : " ").font(.system(size: 10, weight: .semibold)).foregroundStyle(model.tint(p.id).ink)
                            }
                        }.padding(.vertical, 3).frame(maxWidth: .infinity)
                    }.help(tip(d, sums))
                } else { Color.clear.frame(height: 1) }
            }
        }
    }
    private func number(_ d: Date, _ now: Date) -> some View {
        let today = Days.calendar.isDate(d, inSameDayAs: now)
        return Text("\(Days.calendar.component(.day, from: d))").font(.system(size: 11, weight: today ? .bold : .regular)).foregroundStyle(today ? Color.white : .ink)
            .frame(width: 22, height: 18).background { if today { Capsule().fill(model.tint(model.me).gradient) } }
    }
    private func dayButton<V: View>(_ d: Date, @ViewBuilder _ label: () -> V) -> some View {
        Button { model.picked = model.picked == d ? nil : d } label: {
            label().background(model.picked == d ? Color.track : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func tip(_ d: Date, _ sums: [TimeInterval]) -> String {
        ([d.formatted(.dateTime.weekday(.wide).month(.wide).day())] + zip(model.sorted, sums).map { "\(model.name($0)): \(Show.hours($1))" }).joined(separator: "\n")
    }
    private func log(_ days: [Date], _ list: [Shift], _ now: Date) -> some View {
        let groups: [(day: Date, items: [Shift])] = days.reversed().filter { model.picked == nil || model.picked == $0 }
            .map { d in (d, list.filter { $0.start >= d && $0.start < Days.add(1, d) }.reversed()) }.filter { !$0.items.isEmpty }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(model.picked.map { $0.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) } ?? "Entries").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.soft)
                Spacer()
                if (model.picked ?? now) <= now { Button { model.add(on: model.picked) } label: { Label("Add hours", systemImage: "plus") }.buttonStyle(SoftButton()) }
            }.padding(.leading, 8)
            if groups.isEmpty { Text(model.visible == nil ? "Loading…" : model.picked != nil ? "No hours logged that day" : "No hours logged this \(model.tab.rawValue.lowercased())").foregroundStyle(Color.soft).padding(8) }
            Tall(limit: 170) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups, id: \.day) { g in
                        if model.picked == nil { Text(g.day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).font(.system(size: 11)).foregroundStyle(Color.soft).padding(.horizontal, 8).padding(.top, 6) }
                        ForEach(g.items) { EntryRow(model: model, shift: $0, now: now, showName: true) }
                    }
                }
            }
        }.card(8)
    }
}

struct EditorView: View {
    @ObservedObject var model: Model
    var body: some View {
        if let d = model.draft {
            let tint = model.tint(model.me), problem = model.problem(d)
            VStack(spacing: 12) {
                HStack {
                    Text(d.kind == .add ? "Add hours" : d.kind == .earlier ? "When did you start?" : "Edit entry").font(.system(size: 17, weight: .bold, design: .rounded))
                    Spacer()
                    Text(Show.hours((d.end ?? Date()).timeIntervalSince(d.start))).font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(tint.ink)
                }.padding(.horizontal, 4)
                VStack(spacing: 12) {
                    row("Start", Binding(get: { model.draft?.start ?? d.start }, set: { new in
                        // Moving the start to another day takes the end along.
                        if let e = model.draft?.end, d.kind == .add, !Days.calendar.isDate(new, inSameDayAs: d.start) { model.draft?.end = e.addingTimeInterval(Days.start(new).timeIntervalSince(Days.start(d.start))) }
                        model.draft?.start = new
                    }))
                    if d.end != nil { row("End", Binding(get: { model.draft?.end ?? Date() }, set: { model.draft?.end = $0 })) }
                    if d.kind == .earlier {
                        HStack(spacing: 4) {
                            ForEach([5, 15, 30, 60], id: \.self) { m in
                                Button("−\(m)m") { model.draft?.start = d.start.addingTimeInterval(Double(-m * 60)) }.buttonStyle(SoftButton(color: .ink)).background(Color.track.opacity(0.6), in: Capsule())
                            }
                        }
                    }
                    if d.kind == .edit, d.original?.end == nil {
                        Toggle("Still working", isOn: Binding(get: { d.end == nil }, set: { model.draft?.end = $0 ? nil : Date() })).toggleStyle(.switch).controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.card()
                if let text = problem ?? (model.message.isEmpty ? nil : model.message) { Text(text).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4) }
                HStack(spacing: 8) {
                    Button("Cancel") { model.draft = nil; model.message = "" }.buttonStyle(BigButton(tint: tint, filled: false)).keyboardShortcut(.cancelAction)
                    Button(d.kind == .earlier && d.original == nil ? "Clock in" : "Save") { model.saveDraft() }.buttonStyle(BigButton(tint: tint)).keyboardShortcut(.defaultAction).disabled(problem != nil || model.busy)
                }
                if d.kind == .edit { Button { model.deleteDraft() } label: { Label("Delete entry", systemImage: "trash") }.buttonStyle(SoftButton(color: .warn)).disabled(model.busy) }
            }
        }
    }
    private func row(_ label: String, _ date: Binding<Date>) -> some View {
        HStack {
            Text(label).fontWeight(.medium); Spacer()
            DatePicker(label, selection: date, displayedComponents: [.date, .hourAndMinute]).datePickerStyle(.stepperField).labelsHidden()
        }
    }
}

struct LoginView: View {
    @ObservedObject var model: Model
    @State private var joining = false
    @State private var code = ""
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(joining ? "Create your account" : "Log in").font(.system(size: 20, weight: .bold, design: .rounded))
            Text(joining ? "Use the invite code you were sent." : "See who’s working and clock in.").foregroundStyle(Color.soft).padding(.top, -8)
            VStack(spacing: 8) {
                if joining { TextField("Invite code", text: $code); TextField("Name", text: $name) }
                TextField("Email", text: $email).textContentType(.username)
                SecureField("Password", text: $password).textContentType(.password).onSubmit(go)
            }.textFieldStyle(.roundedBorder).controlSize(.large)
            if !model.message.isEmpty { Text(model.message).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true) }
            Button(joining ? "Create account" : "Log in", action: go).buttonStyle(BigButton(tint: Tint.all[0])).disabled(model.busy || email.isEmpty || password.isEmpty || (joining && (code.isEmpty || name.isEmpty || password.count < 8)))
            HStack {
                Button(joining ? "I have an account" : "I have an invite code") { joining.toggle(); model.message = "" }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }.buttonStyle(SoftButton())
        }.card(18)
    }
    private func go() { model.logIn(email: email, password: password, name: joining ? name : nil, code: code) }
}
