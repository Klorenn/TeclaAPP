import Foundation
import Observation

/// What a receiver connection asks of the keyboard for its saves: `ReceiverLightingWriter`, or
/// a fake in tests.
public protocol ReceiverSaveLink: Sendable {
    func read() async throws -> ReceiverLighting
    func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> ReceiverSaveReceipt
}

extension ReceiverLightingWriter: ReceiverSaveLink {}

/// Saving over the receiver, for a keyboard 0x05 identified on the connection as `model`: what
/// has been read for it (the LED block and the palettes, so the controls start from what the
/// keyboard holds) and the saves (`ReceiverLightingWriter`). The app reads through `round`
/// when the keyboard answers (after the identity, on its own ticks); nothing here polls.
@MainActor @Observable
public final class ReceiverConnection {
    public let model: KeyboardModel
    /// The LED block (0x44), as read or as confirmed by the last save.
    public private(set) var block: [UInt8]?
    /// The palettes (0x49), as read or as confirmed by the last save.
    public private(set) var palettes: [UInt8]?
    /// `block` and `palettes` for the controls.
    public private(set) var lighting: LightingSummary?
    /// Why the last read failed (`ErrorText`).
    public private(set) var message: String?
    /// A save is running.
    public private(set) var busy = false

    @ObservationIgnored private let link: any ReceiverSaveLink
    @ObservationIgnored private var closed = false

    public init(model: KeyboardModel, link: any ReceiverSaveLink) {
        self.model = model
        self.link = link
    }

    /// The model shares the F99 Pro's effect list and block layout.
    public var writable: Bool { SafetyGate.writableOnReceiver.contains(model) }

    /// Whether «Aplicar» can save the lighting now: only once it has been read, so the controls
    /// start from what the keyboard holds.
    public var saveAvailability: CableSaveAvailability {
        if busy { return .saving }
        guard writable else { return .unsupported }
        return lighting == nil ? .reading : .ready
    }

    /// Reads the lighting if it is not known yet, or with `rereading` anyway (the keyboard may
    /// have changed it while it slept). Nothing for a model that cannot be saved.
    public func round(rereading: Bool = false) async {
        guard writable, !closed, !busy, rereading || lighting == nil else { return }
        do {
            let read = try await link.read()
            guard !closed, !busy else { return }
            remember(block: read.block, palettes: read.palettes)
            message = nil
        } catch SessionError.userTyping {
            // Read on the next round.
        } catch {
            guard !closed, !(error is CancellationError) else { return }
            message = ErrorText.message(for: error)
        }
    }

    /// The connection went away: nothing in flight changes anything any more.
    public func close() { closed = true }

    /// What was read is no longer known to hold (the keyboard slept): read it again first.
    public func forget() {
        guard !busy else { return }
        block = nil
        palettes = nil
        lighting = nil
    }

    /// Saves the lighting (`ReceiverLightingWriter.apply`); `nil`, sending nothing, unless
    /// `saveAvailability` is `.ready`. `beforeSending` runs once the save is marked busy (it stops
    /// the preview, which shares the receiver).
    ///
    /// Then the state is what the save read back: confirmed, or (not confirmed) what the reread
    /// found. A save not confirmed without a reread forgets the lighting and reads it at once.
    public func applyLighting(_ change: LightingChange, color: KeyColor?,
                              beforeSending: @MainActor () async -> Void) async -> CableSaveOutcome? {
        guard saveAvailability == .ready else { return nil }
        busy = true
        await beforeSending()
        let link = link
        let outcome: CableSaveOutcome
        var unknown = false
        do {
            let receipt = try await link.apply(change, color: color.map { ($0.r, $0.g, $0.b) })
            if !closed { remember(block: receipt.lighting.block, palettes: receipt.lighting.palettes ?? palettes) }
            let text = receipt.wroteAnything ? "Guardado por el receptor y comprobado" : "Ya estaba así; no se envió nada"
            let backup = receipt.backup.map { " · copia previa \($0.lastPathComponent)" } ?? ""
            outcome = CableSaveOutcome(text: text, isError: false, summary: text + backup)
        } catch {
            if case ReceiverSaveError.writeNotConfirmed(_, _, let reread) = error, !closed {
                if let reread {
                    remember(block: reread.block, palettes: reread.palettes ?? palettes)
                } else {
                    block = nil
                    palettes = nil
                    lighting = nil
                    unknown = true
                }
            }
            let text = ErrorText.message(for: error)
            outcome = CableSaveOutcome(text: text, isError: true, summary: text)
        }
        busy = false
        if unknown { await round() }
        return outcome
    }

    private func remember(block: [UInt8], palettes: [UInt8]?) {
        self.block = block
        self.palettes = palettes
        lighting = LightingSummary.parse(block, palette: palettes)
    }
}
