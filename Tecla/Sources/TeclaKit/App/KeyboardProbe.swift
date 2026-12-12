/// Detects a keyboard switched off while shown as connected: a battery poll that gets no reply
/// triggers ONE `identify()` probe, but only if no 0x13 frame arrived since the previous poll.
public enum KeyboardProbe {
    public static func shouldProbe(pollNoResponse: Bool, frameSinceLastPoll: Bool) -> Bool {
        pollNoResponse && !frameSinceLastPoll
    }

    /// The probe's `noResponse` means asleep; any answer keeps the keyboard connected.
    public static func isAsleep(probeNoResponse: Bool) -> Bool { probeNoResponse }
}
