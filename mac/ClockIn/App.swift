import AppKit
import Combine
import ServiceManagement
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        #if DEBUG
        if CommandLine.arguments.contains("-check") { Checks.run(); return }
        #endif
        let app = NSApplication.shared, delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

enum LoginItem {
    static var on: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) -> Bool {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; return true } catch { return false }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private lazy var model = Model(client: Client())
    private var bar: MenuBar?
    private var notch: Notch?
    private var watch: Set<AnyCancellable> = []
    private var awake: NSObjectProtocol?

    func applicationDidFinishLaunching(_ n: Notification) {
        // Two copies would fight over the login. A newer version takes over from an older one.
        let mine = Self.build(Bundle.main.bundleURL)
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "") where other != .current {
            if Self.build(other.bundleURL) >= mine { exit(0) }
            other.terminate()
            let limit = Date().addingTimeInterval(5)
            while !other.isTerminated, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            if !other.isTerminated { exit(0) }
        }
        // Without this, macOS slows our timer down and a working Mac could look like one that is off. The Mac can still sleep.
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Tracking hours")
        NSApp.mainMenu = editMenu() // Copy and paste in the login fields.

        let power = NSWorkspace.shared.notificationCenter
        power.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.model.macStopping() } }
        power.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.model.macWoke() } }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in self?.place() }.store(in: &watch)
        UserDefaults.standard.publisher(for: \.inNotch).dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.place() }.store(in: &watch)
        place()
        Task { await model.start() }
    }

    private static func build(_ url: URL?) -> Int { (url.flatMap(Bundle.init(url:))?.infoDictionary?["CFBundleVersion"] as? String).flatMap(Int.init) ?? 0 }

    /// Shut down, restart, log out and Quit all come through here.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { model.macStopping(); return .terminateNow }

    private func place() {
        let wanted = UserDefaults.standard.object(forKey: "inNotch") as? Bool ?? true
        notch?.close(); notch = nil
        if wanted, let screen = Notch.screen { bar = nil; notch = Notch(model, screen) } else if bar == nil { bar = MenuBar(model) }
    }
    private func editMenu() -> NSMenu {
        let main = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = edit; main.addItem(NSMenuItem()); main.addItem(item)
        return main
    }
}
extension UserDefaults { @objc dynamic var inNotch: Bool { object(forKey: "inNotch") as? Bool ?? true } }

@MainActor
final class MenuBar {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let model: Model
    private var watch: Set<AnyCancellable> = []

    init(_ model: Model) {
        self.model = model
        item.autosaveName = "ClockIn"
        let host = NSHostingController(rootView: MainView(model: model).background(Color.back.ignoresSafeArea()))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        item.button?.target = self; item.button?.action = #selector(click); item.button?.imagePosition = .imageLeading
        model.changed = { [weak self] in self?.draw() }
        Timer.publish(every: 10, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.draw() }.store(in: &watch)
        draw()
    }
    deinit { NSStatusBar.system.removeStatusItem(item) }

    private func draw() {
        let open = model.openShift
        item.button?.image = NSImage(systemSymbolName: open == nil ? "clock" : "clock.fill", accessibilityDescription: "Clock In")
        item.button?.title = open.map { " " + Show.short($0.length(now: Date())) } ?? ""
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    }
    @objc private func click() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}
