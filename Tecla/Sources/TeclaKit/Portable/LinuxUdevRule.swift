/// The udev rule that lets the person at the computer open the keyboard on Linux (hidraw), for
/// the AULA F99 Pro's cable, receiver and the Blade control interface: `uaccess` gives the logged-in user access, with
/// no group to join. The Blade line matches the mouse-protocol interface (the lighting control),
/// never the keyboard protocol the person types on. The packages install it; the window offers
/// `installCommand` when it is missing (`connection.help`, desktop/PUENTE.md).
public enum LinuxUdevRule {
    /// Where the rule goes.
    public static let path = "/etc/udev/rules.d/70-tecla.rules"

    private static let bladeIDs = BladeCatalog.productIDs.sorted().map {
        String(("0000" + String($0, radix: 16)).suffix(4))
    }.joined(separator: "|")

    /// Match the USB device and interface on separate lines: ATTRS conditions within a
    /// single rule have to match the same parent. Never grant access to typing interfaces.
    public static let lines = [
        #"KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="258a", ATTRS{idProduct}=="010c", TAG+="uaccess""#,
        #"KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3554", ATTRS{idProduct}=="fa09", TAG+="uaccess""#,
        #"KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="1532", ATTRS{idProduct}=="\#(bladeIDs)", ENV{TECLA_BLADE}="1""#,
        #"KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ENV{TECLA_BLADE}=="1", ATTRS{bInterfaceProtocol}=="02", TAG+="uaccess""#,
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
