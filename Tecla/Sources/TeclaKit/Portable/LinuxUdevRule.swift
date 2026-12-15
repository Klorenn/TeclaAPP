/// The udev rule that lets the person at the computer open the keyboard on Linux (hidraw), for
/// the AULA F99 Pro's cable and 2.4G receiver: `uaccess` gives the logged-in user access, with
/// no group to join. The packages install it; the window offers `installCommand` when it is
/// missing (`connection.help`, desktop/PUENTE.md).
public enum LinuxUdevRule {
    /// Where the rule goes.
    public static let path = "/etc/udev/rules.d/70-tecla.rules"

    /// The rule, one line per device (the packaging is checked against these).
    public static let lines = [
        #"KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="258a", ATTRS{idProduct}=="010c", TAG+="uaccess""#,
        #"KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3554", ATTRS{idProduct}=="fa09", TAG+="uaccess""#,
    ]

    /// The rule file's contents.
    public static var text: String { lines.joined(separator: "\n") + "\n" }

    /// One line to paste in a terminal, for every kind of install (the AppImage included, which
    /// cannot install files): writes `lines` to `path`, then reloads the rules and applies them
    /// to the keyboards already plugged in, so no re-plug or restart is needed. Each line is
    /// single-quoted for the shell (none holds a single quote).
    public static var installCommand: String {
        let quoted = lines.map { "'\($0)'" }.joined(separator: " ")
        return "printf '%s\\n' \(quoted) | sudo tee \(path) > /dev/null"
            + " && sudo udevadm control --reload-rules"
            + " && sudo udevadm trigger --subsystem-match=hidraw --action=change"
    }
}
