import Foundation
import Observation
import TeclaKit

/// Phase 2 live preview: while on, paints the whole keyboard one colour with `0x88`
/// (`LivePreview.wholeBoard`) once a second. Nothing is saved on the keyboard: it goes back to
/// its own effect a moment after the frames stop.
///
/// Never more than one `sendLive` outstanding: a tick that comes while the previous send is still
/// waiting (for instance while the user types) is skipped, not queued. Turns itself off after
/// 60 s, on any error (with a short note) and when the connection changes. Only runs with a
/// session in state `.connected(_)` (a known model; `SafetyGate` enforces that too).
@MainActor @Observable
final class PreviewController {
    static let interval: Duration = .seconds(1)
    static let maxDuration: Duration = .seconds(60)

    private(set) var isActive = false
    /// Why the last preview ended, when it was not the user.
    private(set) var note: String?

    /// The session while the state is `.connected(_)`, otherwise `nil`.
    @ObservationIgnored private let connectedSession: @MainActor () -> KeyboardSession?
    @ObservationIgnored private var color: (UInt8, UInt8, UInt8) = (0, 0, 0)
    /// The current run, or the last one (possibly still finishing a cancelled send).
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var run = 0

    init(connectedSession: @escaping @MainActor () -> KeyboardSession?) {
        self.connectedSession = connectedSession
    }

    /// Starts the preview, or changes its colour if it is already on (from the next tick).
    func start(color: (UInt8, UInt8, UInt8)) {
        self.color = color
        guard !isActive else { return }
        guard let session = connectedSession() else {
            note = tr("La vista previa necesita el teclado conectado por el receptor.")
            return
        }
        isActive = true
        note = nil
        run += 1
        let current = run
        let previous = task
        task = Task { [weak self] in
            await previous?.value  // a stopped run may still be finishing its last send
            await self?.loop(session, current)
        }
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        task?.cancel()
    }

    /// Stops the preview and returns once its last send over the receiver has finished, so a
    /// save by cable never overlaps it (the session closure refuses new runs meanwhile).
    func stopAndWait() async {
        stop()
        await task?.value
    }

    /// The keyboard state changed: the preview ends.
    func connectionChanged() {
        guard isActive else { return }
        stop()
        note = tr("La vista previa se detuvo porque cambió la conexión.")
    }

    private func loop(_ session: KeyboardSession, _ current: Int) async {
        let clock = ContinuousClock()
        let deadline = clock.now + Self.maxDuration
        var tick = clock.now
        while isRunning(current) {
            guard connectedSession() === session else {
                return end(current, note: tr("La vista previa se detuvo porque cambió la conexión."))
            }
            let (red, green, blue) = color
            do {
                try await session.sendLive(LivePreview.wholeBoard(red: red, green: green, blue: blue))
            } catch is CancellationError {
                return end(current, note: nil)  // after `stop()` this changes nothing
            } catch {
                return end(current, note: ErrorText.message(for: error))
            }
            // Next whole tick after now: ticks missed while the send waited are skipped.
            repeat { tick += Self.interval } while tick <= clock.now
            guard tick < deadline else {
                return end(current, note: tr("La vista previa se apagó sola a los 60 s."))
            }
            do { try await clock.sleep(until: tick) } catch { return }
        }
    }

    private func isRunning(_ current: Int) -> Bool {
        current == run && isActive && !Task.isCancelled
    }

    private func end(_ current: Int, note: String?) {
        guard current == run, isActive else { return }
        isActive = false
        self.note = note
    }
}
