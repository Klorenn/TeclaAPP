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

/// Quitting while a save runs: the app waits for the save to end (a block that has begun is sent
/// whole, and what was written is read back) before it quits, but never longer than `cap`.
public enum QuitWhileSaving {
    /// The longest a quit waits for a save.
    public static let cap: Duration = .seconds(15)
    /// How often it looks whether the save has ended.
    public static let poll: Duration = .milliseconds(100)

    /// Returns `true` once `saving()` says no, or `false` when `cap` has gone by first.
    @MainActor
    public static func wait(clock: any CableClock = ContinuousCableClock(), cap: Duration = cap, poll: Duration = poll,
                            saving: @MainActor () -> Bool) async -> Bool {
        let start = clock.now()
        while saving() {
            let left = cap - (clock.now() - start)
            guard left > .zero else { return false }
            do {
                try await clock.sleep(for: min(poll, left))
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
