import AppKit
import Combine
import SwiftUI

/// The black strip around the camera. Point at it and it opens.
@MainActor
final class Notch {
    static var screen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil } }

    final class State: ObservableObject {
        @Published var open = false
        @Published var height: CGFloat = 300
        var notch = CGSize(width: 180, height: 32)
        let wing: CGFloat = 54
        let wide: CGFloat = 368
    }
    private final class Panel: NSPanel { override var canBecomeKey: Bool { true } }

    private let state = State()
    private let model: Model
    private let panel: Panel
    private let frame: NSRect
    private var monitors: [Any] = []
    private var closing: DispatchWorkItem?
    private var menuOpen = false
    private var watch: Set<AnyCancellable> = []

    init(_ model: Model, _ screen: NSScreen) {
        self.model = model
        let f = screen.frame, left = screen.auxiliaryTopLeftArea?.width ?? 0, right = screen.auxiliaryTopRightArea?.width ?? 0
        state.notch = CGSize(width: f.width - left - right, height: screen.safeAreaInsets.top)
        let width = max(state.wide, state.notch.width + 2 * state.wing) + 40
        frame = NSRect(x: f.minX + left + state.notch.width / 2 - width / 2, y: f.maxY - 800, width: width, height: 800)
        panel = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .init(Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false; panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: NotchView(model: model, state: state))
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        model.changed = {}

        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in MainActor.assumeIsolated { self?.moved() } }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] e in MainActor.assumeIsolated { self?.moved() }; return e }) { monitors.append(m) }
        NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification).sink { [weak self] _ in self?.menuOpen = true }.store(in: &watch)
        NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification).sink { [weak self] _ in self?.menuOpen = false; self?.moved() }.store(in: &watch)
    }
    func close() { closing?.cancel(); monitors.forEach(NSEvent.removeMonitor); monitors = []; panel.orderOut(nil) }

    private var area: NSRect {
        let w = state.open ? state.wide : state.notch.width + 2 * state.wing, h = state.open ? state.notch.height + state.height : state.notch.height
        return NSRect(x: frame.midX - w / 2, y: frame.maxY - h, width: w, height: h + 2).insetBy(dx: state.open ? -10 : 0, dy: state.open ? -10 : 0)
    }
    private func moved() {
        if area.contains(NSEvent.mouseLocation) {
            closing?.cancel(); closing = nil
            if !state.open {
                panel.ignoresMouseEvents = false
                withAnimation(.spring(duration: 0.38, bounce: 0.18)) { state.open = true }
                panel.makeKey()
            }
        } else if state.open, closing == nil, !menuOpen, model.draft == nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                closing = nil
                if area.contains(NSEvent.mouseLocation) || menuOpen || model.draft != nil { return }
                withAnimation(.spring(duration: 0.3)) { self.state.open = false }
                panel.ignoresMouseEvents = true
                panel.resignKey()
            }
            closing = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }
}

struct NotchView: View {
    @ObservedObject var model: Model
    @ObservedObject var state: Notch.State
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                TimelineView(.periodic(from: .now, by: 10)) { t in
                    HStack {
                        HStack(spacing: 5) { ForEach(model.sorted) { p in Circle().fill(model.open(p.id) != nil ? AnyShapeStyle(model.tint(p.id).gradient) : AnyShapeStyle(Color.white.opacity(0.22))).frame(width: 8, height: 8) } }
                        Spacer()
                        if let s = model.openShift { Text(Show.short(s.length(now: t.date))).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit() }
                        else { Image(systemName: "clock").font(.system(size: 11, weight: .semibold)).opacity(0.6) }
                    }.foregroundStyle(.white).padding(.horizontal, 14)
                }.frame(height: state.notch.height).accessibilityLabel("Clock In")
                if state.open {
                    MainView(model: model).fixedSize(horizontal: false, vertical: true)
                        .background { GeometryReader { g in Color.clear.onAppear { state.height = g.size.height }.onChange(of: g.size.height) { _, h in state.height = h } } }
                        .transition(.opacity)
                }
            }
            .frame(width: state.open ? state.wide : state.notch.width + 2 * state.wing)
            .background(.black)
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: state.open ? 26 : 11, bottomTrailingRadius: state.open ? 26 : 11, style: .continuous))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}
