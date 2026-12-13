import Foundation

extension SaveLink {
    /// Where «Aplicar» saves: by cable whenever one is open (it is preferred), otherwise over the
    /// receiver while it reaches a keyboard it has identified; `nil` with neither.
    public static func preferred(cableOpen: Bool, receiverReaches: Bool) -> SaveLink? {
        if cableOpen { return .cable }
        return receiverReaches ? .receiver : nil
    }

    /// A save started for this link is only made while it is still the one to save over.
    public func isStill(_ current: SaveLink?) -> Bool { current == self }
}

/// The first save of a run over each link asks first, each on its own: by radio the question
/// says other things than by cable, so a yes to one is not a yes to the other.
public struct SaveConfirmations: Equatable, Sendable {
    private var confirmed: Set<SaveLink> = []

    public init() {}

    /// What to do with a yes to the question about `asked`.
    public enum Answer: Equatable, Sendable {
        /// The link is the one asked about: save over it.
        case save(SaveLink)
        /// The link changed while the question was open: save nothing, and ask again with the
        /// text of the link there is now.
        case askAgain(SaveLink)
        /// No link is left to save over.
        case unavailable
    }

    /// Whether a save over `link` asks first.
    public func needsConfirmation(_ link: SaveLink?) -> Bool {
        link.map { !confirmed.contains($0) } ?? true
    }

    /// The user said yes to the question that spoke of `asked`; `current` is where a save would
    /// go now. Only a yes to the link still in use counts, and only for that link.
    public mutating func confirm(asked: SaveLink, current: SaveLink?) -> Answer {
        guard let current else { return .unavailable }
        guard asked.isStill(current) else { return .askAgain(current) }
        confirmed.insert(asked)
        return .save(asked)
    }
}

/// Whether a block of a save over the receiver is on its way to the keyboard right now: from
/// just before its first chunk until its last one has gone (or a send failed). The writers mark
/// it (`ReceiverLightingWriter`); a quit reads it, so it never cuts a block halfway.
public final class BlocksInFlight: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    public init() {}

    /// A block is being sent.
    public var any: Bool { lock.withLock { count > 0 } }

    func begin() { lock.withLock { count += 1 } }
    func end() { lock.withLock { count -= 1 } }
}

/// The saves «Aplicar» has started and that have not ended, by cable or over the receiver, kept
/// so that quitting the app can stop them first.
///
/// A quit (`cancelForQuit`, then `waitToQuit`) cancels them at once. By the writers' own rules a
/// cancelled save starts no new block and sends to its end the one it had begun
/// (`ReceiverLightingWriter`); by cable, it sends no further report. So the quit only has to
/// wait for a block already on its way, and the save cannot begin one late and have the quit
/// cut it.
@MainActor
public final class RunningSaves {
    /// Marked by the receiver's writers while a block is on its way.
    public let blocks = BlocksInFlight()
    private var tasks: [UInt64: Task<Void, Never>] = [:]
    private var lastID: UInt64 = 0
    private var quitting = false

    public init() {}

    /// Some save has not ended.
    public var isRunning: Bool { !tasks.isEmpty }

    /// Runs `save` as a task of its own, kept until it ends. Nothing once a quit was asked for.
    public func start(_ save: @escaping @MainActor () async -> Void) {
        guard !quitting else { return }
        lastID += 1
        let id = lastID
        tasks[id] = Task { @MainActor [weak self] in
            await save()
            self?.tasks[id] = nil
        }
    }

    /// A quit was asked for: cancels every running save, now, and lets no other start. `false`
    /// with none running: there is nothing to wait for.
    public func cancelForQuit() -> Bool {
        quitting = true
        tasks.values.forEach { $0.cancel() }
        return isRunning
    }

    /// After `cancelForQuit`: returns once the saves have ended (`true`), or after `cap` if no
    /// block is on its way then (`false`); see `QuitWhileSaving.wait`.
    public func waitToQuit(clock: any CableClock = ContinuousCableClock(), cap: Duration = QuitWhileSaving.cap,
                           poll: Duration = QuitWhileSaving.poll) async -> Bool {
        await QuitWhileSaving.wait(clock: clock, cap: cap, poll: poll, saving: { self.isRunning }, sending: { self.blocks.any })
    }
}

/// Quitting while a save runs: the save is cancelled (`RunningSaves`) and the app waits for it
/// to end before it quits. Cancelled, a save ends at once unless a block is on its way; that
/// block is sent whole (37 chunks at 50 ms: under 2 s), and nothing after it.
public enum QuitWhileSaving {
    /// The longest a quit waits for a save that has no block on its way.
    public static let cap: Duration = .seconds(15)
    /// How often it looks whether the save has ended.
    public static let poll: Duration = .milliseconds(100)

    /// Returns `true` once `saving()` says no, or `false` when `cap` has gone by first. The cap
    /// never cuts a block: while `sending()` says one is on its way, the wait goes on past it,
    /// until that block is over.
    @MainActor
    public static func wait(clock: any CableClock = ContinuousCableClock(), cap: Duration = cap, poll: Duration = poll,
                            saving: @MainActor () -> Bool, sending: @MainActor () -> Bool = { false }) async -> Bool {
        let start = clock.now()
        while saving() {
            let left = cap - (clock.now() - start)
            if left <= .zero, !sending() { return false }
            do {
                try await clock.sleep(for: left > .zero ? min(poll, left) : poll)
            } catch {
                return !saving()
            }
        }
        return true
    }
}

/// The receiver's periodic work (the battery poll, the reads a save still needs, the identify
/// retries): all of it asks the keyboard something by radio.
public enum ReceiverTick {
    /// Whether a tick may ask now: not while another request of the connection is in flight, and
    /// not while a save by cable is writing the keyboard. A tick that may not is skipped.
    public static func mayAsk(requestsInFlight: Int, cableSaving: Bool) -> Bool {
        requestsInFlight == 0 && !cableSaving
    }
}
