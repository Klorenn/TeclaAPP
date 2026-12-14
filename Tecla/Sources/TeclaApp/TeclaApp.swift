#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import SwiftUI
import TeclaKit

extension Notification.Name {
    static let teclaOpenSettings = Notification.Name("local.tecla.openSettings")
}

/// Opening Tecla again (Finder, Spotlight, `open`) shows the settings window: on a Mac with a
/// notch the menu-bar icon can be hidden, and this is the way in that never depends on it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The saves to the keyboard that are running (`AppModel.saves`); `TeclaApp.init` sets it.
    @MainActor static var saves: RunningSaves?
    /// A quit is waiting for a save: it is answered once.
    private var waitingToQuit = false

    /// `NSApp` may not exist yet in `TeclaApp.init`.
    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance.stored().apply()
    }

    /// Quitting in the middle of a save would cut a block halfway. So a quit first cancels the
    /// saves, here and now: from this moment no block begins, by cable or over the receiver, and
    /// no save starts. Then it waits for them to end (`RunningSaves.waitToQuit`): a block already
    /// on its way over the receiver is sent whole (under 2 s) and the quit never cuts it; a
    /// cancelled save with no block on its way is waited for 15 s at most. `willTerminate` comes
    /// after the answer, as with any quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if waitingToQuit { return .terminateLater }
        guard let saves = Self.saves, saves.cancelForQuit() else { return .terminateNow }
        waitingToQuit = true
        Task { @MainActor in
            _ = await saves.waitToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NotificationCenter.default.post(name: .teclaOpenSettings, object: nil)
        return true
    }
}

/// The menu-bar label. It is the one view alive for the whole run, so it also opens the
/// settings window on reopen, the welcome on the first run, and keeps `estado.txt` current.
private struct MenuLabel: View {
    let model: AppModel
    let prefs: AppPreferences
    @Environment(\.openWindow) private var openWindow
    /// The label appears again whenever its `id` changes: the welcome opens once.
    @State private var welcomeShown = false

    var body: some View {
        // Read for Observation: the texts below follow the language.
        let _ = prefs.language
        let title = StatusFormatter.menuTitle(model.currentBattery)
        let charging = model.currentBattery?.isCharging == true
        let status = StatusFile.text(for: model)
        HStack(spacing: 4) {
            Image(systemName: "keyboard")
            // The bolt goes inside the Text: the menu bar keeps one image and one text.
            Text(charging ? "\(title) \(Image(systemName: "bolt.fill"))" : "\(title)")
        }
        .id(title + (charging ? " ⚡" : ""))
        .onAppear {
            StatusFile.write(status)
            if prefs.isFirstRun, !welcomeShown {
                welcomeShown = true
                openWindow(id: "welcome")
                NSApp.activate()
            }
        }
        .onChange(of: status) { _, new in StatusFile.write(new) }
        .onReceive(NotificationCenter.default.publisher(for: .teclaOpenSettings)) { _ in
            openWindow(id: "settings")
            NSApp.activate()
        }
    }
}

/// Started by `Entry`.
struct TeclaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var loginItem = LoginItem()
    @State private var keyLabels = KeyLabels()
    @State private var prefs: AppPreferences

    init() {
        Self.leaveIfAlreadyRunning()
        let prefs = AppPreferences()
        prefs.applyAtLaunch()
        // «Salir» with the welcome open quits without its `onDisappear`: save here, or it asks again.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { prefs.saveIfUnanswered() }
        }
        _prefs = State(initialValue: prefs)
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.saves = model.saves
        model.start()
    }

    /// Only one Tecla at a time (`SingleInstance`): a copy launched earlier and still running
    /// is brought forward and this one quits before opening anything.
    private static func leaveIfAlreadyRunning() {
        let bundleID = Bundle.main.bundleIdentifier
        let running = (bundleID.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } ?? [])
            .filter { !$0.isTerminated }
        let own = NSRunningApplication.current
        guard let pid = SingleInstance.copyToDeferTo(
            bundleID: bundleID, own: SingleInstance.Copy(pid: own.processIdentifier, launched: own.launchDate),
            running: running.map { SingleInstance.Copy(pid: $0.processIdentifier, launched: $0.launchDate) })
        else { return }
        running.first { $0.processIdentifier == pid }?.activate()
        exit(0)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model, loginItem: loginItem, prefs: prefs)
        } label: {
            MenuLabel(model: model, prefs: prefs)
        }

        Window("Tecla", id: "settings") {
            SettingsWindow(model: model, keyLabels: keyLabels, prefs: prefs, loginItem: loginItem)
        }
        .defaultSize(width: 1040, height: 780)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // First run only (`MenuLabel` opens it): the language and the appearance.
        Window("Tecla", id: "welcome") {
            WelcomeView(prefs: prefs)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}
#endif
