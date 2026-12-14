import Foundation
import Synchronization
import Testing
@testable import TeclaApp
import TeclaKit

@Test func versionIsWhatTheCorePrints() {
    #expect(AppVersion.text == "\(AppVersion.version) (\(AppVersion.build))")
}

// Off the Mac, notifications go to `Notifier.sink` (the bridge's); the Mac's go to the system.
#if !os(macOS)
@MainActor
@Test func notificationsGoToTheSinkOrNowhere() {
    let received = Mutex<[[String]]>([])
    Notifier.sink = nil
    Notifier.send(.low20)  // dropped

    Notifier.sink = { title, body in received.withLock { $0.append([title, body]) } }
    defer { Notifier.sink = nil }
    Localization.withLanguage(.es) {
        Notifier.send(.low10)
        Notifier.sendChargeComplete(model: nil)
    }
    let all = received.withLock { $0 }
    #expect(all.count == 2)
    #expect(all.first == ["Batería del teclado al 10 %", ""])
    #expect(all.last?.first == Localization.withLanguage(.es) { ChargeCompletePolicy.title })
}
#endif
