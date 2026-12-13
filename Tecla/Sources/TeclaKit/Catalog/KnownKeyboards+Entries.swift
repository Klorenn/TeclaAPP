// The VID:PIDs of `KnownKeyboards`, high and medium confidence only (`docs/otras-marcas.md`).
// Keyboards and keyboard receivers only: no mice, headsets or other devices.

extension KnownKeyboards {
    /// OpenRGB `LogitechControllerDetect.cpp` (H). G213/G813/G815 are wired only (page 0xFF43);
    /// the G915 family has its HID++ long interface (0xFF00/2) on the cable and on its receivers
    /// C541 and C545, which name the receiver. C547 is left out: the research lists it as a
    /// shared LIGHTSPEED receiver that can come with mice, so it goes through the generic checks
    /// (its mouse collection keeps it off the list) and is never a HID++ target.
    static let logitech: [KnownKeyboard] = [
        KnownKeyboard(0x046D, 0xC336, .model(.logitech, "G213 Prodigy")),
        KnownKeyboard(0x046D, 0xC232, .model(.logitech, "G813")),
        KnownKeyboard(0x046D, 0xC33F, .model(.logitech, "G815")),
        KnownKeyboard(0x046D, 0xC33E, .model(.logitech, "G915"), hidppBattery: true),
        KnownKeyboard(0x046D, 0xC343, .model(.logitech, "G915 TKL"), hidppBattery: true),
        KnownKeyboard(0x046D, 0xC541, .receiver(.logitech, "Logitech LIGHTSPEED"), .receiver, hidppBattery: true),
        KnownKeyboard(0x046D, 0xC545, .receiver(.logitech, "Logitech LIGHTSPEED"), .receiver, hidppBattery: true),
    ]

    /// OpenRazer `daemon/openrazer_daemon/hardware/keyboards.py` (H). The HyperSpeed dongle IDs
    /// are each one keyboard's own.
    static let razer: [KnownKeyboard] = [
        KnownKeyboard(0x1532, 0x024E, .model(.razer, "BlackWidow V3")),
        KnownKeyboard(0x1532, 0x0A24, .model(.razer, "BlackWidow V3 TK")),
        KnownKeyboard(0x1532, 0x025A, .model(.razer, "BlackWidow V3 Pro")),
        KnownKeyboard(0x1532, 0x025C, .model(.razer, "BlackWidow V3 Pro"), .receiver),
        KnownKeyboard(0x1532, 0x0258, .model(.razer, "BlackWidow V3 Mini HyperSpeed")),
        KnownKeyboard(0x1532, 0x0271, .model(.razer, "BlackWidow V3 Mini HyperSpeed"), .receiver),
        KnownKeyboard(0x1532, 0x0287, .model(.razer, "BlackWidow V4")),
        KnownKeyboard(0x1532, 0x028D, .model(.razer, "BlackWidow V4 Pro")),
        KnownKeyboard(0x1532, 0x0293, .model(.razer, "BlackWidow V4 X")),
        KnownKeyboard(0x1532, 0x02A5, .model(.razer, "BlackWidow V4 75%")),
        KnownKeyboard(0x1532, 0x02B9, .model(.razer, "BlackWidow V4 Mini HyperSpeed")),
        KnownKeyboard(0x1532, 0x02BA, .model(.razer, "BlackWidow V4 Mini HyperSpeed"), .receiver),
        KnownKeyboard(0x1532, 0x02D7, .model(.razer, "BlackWidow V4 TKL HyperSpeed")),
        KnownKeyboard(0x1532, 0x02D5, .model(.razer, "BlackWidow V4 TKL HyperSpeed"), .receiver),
        KnownKeyboard(0x1532, 0x02D4, .model(.razer, "BlackWidow V4 Low-profile TKL HyperSpeed")),
        KnownKeyboard(0x1532, 0x02D2, .model(.razer, "BlackWidow V4 Low-profile TKL HyperSpeed"), .receiver),
        KnownKeyboard(0x1532, 0x026C, .model(.razer, "Huntsman V2")),
        KnownKeyboard(0x1532, 0x026B, .model(.razer, "Huntsman V2 TKL")),
        KnownKeyboard(0x1532, 0x0266, .model(.razer, "Huntsman V2 Analog")),
        KnownKeyboard(0x1532, 0x0257, .model(.razer, "Huntsman Mini")),
        KnownKeyboard(0x1532, 0x0282, .model(.razer, "Huntsman Mini Analog")),
        KnownKeyboard(0x1532, 0x02A6, .model(.razer, "Huntsman V3 Pro")),
        KnownKeyboard(0x1532, 0x02A7, .model(.razer, "Huntsman V3 Pro TKL")),
        KnownKeyboard(0x1532, 0x02B0, .model(.razer, "Huntsman V3 Pro Mini")),
        KnownKeyboard(0x1532, 0x0295, .model(.razer, "DeathStalker V2")),
        KnownKeyboard(0x1532, 0x0292, .model(.razer, "DeathStalker V2 Pro")),
        KnownKeyboard(0x1532, 0x0290, .model(.razer, "DeathStalker V2 Pro"), .receiver),
        KnownKeyboard(0x1532, 0x0298, .model(.razer, "DeathStalker V2 Pro TKL")),
        KnownKeyboard(0x1532, 0x0296, .model(.razer, "DeathStalker V2 Pro TKL"), .receiver),
        KnownKeyboard(0x1532, 0x025D, .model(.razer, "Ornata V2")),
        KnownKeyboard(0x1532, 0x02A1, .model(.razer, "Ornata V3")),
        KnownKeyboard(0x1532, 0x02A3, .model(.razer, "Ornata V3 TKL")),
        KnownKeyboard(0x1532, 0x0294, .model(.razer, "Ornata V3 X")),
        KnownKeyboard(0x1532, 0x025E, .model(.razer, "Cynosa V2")),
        KnownKeyboard(0x1532, 0x022A, .model(.razer, "Cynosa Chroma")),
        KnownKeyboard(0x1532, 0x023F, .model(.razer, "Cynosa Lite")),
        KnownKeyboard(0x1532, 0x02CD, .model(.razer, "Joro")),
        KnownKeyboard(0x1532, 0x0228, .model(.razer, "BlackWidow Elite")),
        KnownKeyboard(0x1532, 0x0241, .model(.razer, "BlackWidow 2019")),
        KnownKeyboard(0x1532, 0x0221, .model(.razer, "BlackWidow Chroma V2")),
    ]

    /// OpenRGB `CorsairPeripheralControllerDetect.cpp` (legacy) and
    /// `CorsairPeripheralV2Devices.h` (V2), H. Slipstream receiver IDs were not captured.
    static let corsair: [KnownKeyboard] = [
        KnownKeyboard(0x1B1C, 0x1B3D, .model(.corsair, "K55 RGB")),
        KnownKeyboard(0x1B1C, 0x1B17, .model(.corsair, "K65 RGB")),
        KnownKeyboard(0x1B1C, 0x1B37, .model(.corsair, "K65 LUX RGB")),
        KnownKeyboard(0x1B1C, 0x1B39, .model(.corsair, "K65 RAPIDFIRE")),
        KnownKeyboard(0x1B1C, 0x1B4F, .model(.corsair, "K68 RGB")),
        KnownKeyboard(0x1B1C, 0x1B3F, .model(.corsair, "K68 RED")),
        KnownKeyboard(0x1B1C, 0x1BA5, .model(.corsair, "K68 RED SHADOW")),
        KnownKeyboard(0x1B1C, 0x1B13, .model(.corsair, "K70 RGB")),
        KnownKeyboard(0x1B1C, 0x1B36, .model(.corsair, "K70 LUX")),
        KnownKeyboard(0x1B1C, 0x1B33, .model(.corsair, "K70 LUX RGB")),
        KnownKeyboard(0x1B1C, 0x1B38, .model(.corsair, "K70 RAPIDFIRE")),
        KnownKeyboard(0x1B1C, 0x1B49, .model(.corsair, "K70 RGB MK.2")),
        KnownKeyboard(0x1B1C, 0x1B6B, .model(.corsair, "K70 RGB MK.2 SE")),
        KnownKeyboard(0x1B1C, 0x1B55, .model(.corsair, "K70 RGB MK.2 Low Profile")),
        KnownKeyboard(0x1B1C, 0x1BC6, .model(.corsair, "K70 RGB PRO Optomechanical")),
        KnownKeyboard(0x1B1C, 0x1B11, .model(.corsair, "K95 RGB")),
        KnownKeyboard(0x1B1C, 0x1B2D, .model(.corsair, "K95 RGB PLATINUM")),
        KnownKeyboard(0x1B1C, 0x1B82, .model(.corsair, "K95 RGB PLATINUM SE")),
        KnownKeyboard(0x1B1C, 0x1B20, .model(.corsair, "Strafe")),
        KnownKeyboard(0x1B1C, 0x1B44, .model(.corsair, "Strafe Red")),
        KnownKeyboard(0x1B1C, 0x1B48, .model(.corsair, "Strafe MK.2")),
        KnownKeyboard(0x1B1C, 0x1BA1, .model(.corsair, "K55 RGB PRO XT")),
        KnownKeyboard(0x1B1C, 0x1BFD, .model(.corsair, "K70 Core RGB")),
        KnownKeyboard(0x1B1C, 0x2B01, .model(.corsair, "K70 Core RGB TKL")),
        KnownKeyboard(0x1B1C, 0x1BB6, .model(.corsair, "K70 PRO MINI WIRELESS")),
        KnownKeyboard(0x1B1C, 0x1BD3, .model(.corsair, "K70 PRO MINI WIRELESS")),
        KnownKeyboard(0x1B1C, 0x1BC4, .model(.corsair, "K70 RGB PRO")),
        KnownKeyboard(0x1B1C, 0x1BB3, .model(.corsair, "K70 RGB PRO V2")),
        KnownKeyboard(0x1B1C, 0x1BD4, .model(.corsair, "K70 PRO OPX")),
        KnownKeyboard(0x1B1C, 0x1B73, .model(.corsair, "K70 RGB TKL")),
        KnownKeyboard(0x1B1C, 0x1BB9, .model(.corsair, "K70 RGB TKL Champion")),
    ]

    /// OpenRGB `SteelSeriesDevices.h` and `SteelSeriesControllerDetect.cpp` (H). The 2023 and
    /// Gen 3 wireless IDs are each one keyboard's own dongle.
    static let steelSeries: [KnownKeyboard] = [
        KnownKeyboard(0x1038, 0x1202, .model(.steelSeries, "Apex")),
        KnownKeyboard(0x1038, 0x1206, .model(.steelSeries, "Apex 350")),
        KnownKeyboard(0x1038, 0x0616, .model(.steelSeries, "Apex M750")),
        KnownKeyboard(0x1038, 0x1610, .model(.steelSeries, "Apex Pro")),
        KnownKeyboard(0x1038, 0x1612, .model(.steelSeries, "Apex 7")),
        KnownKeyboard(0x1038, 0x1614, .model(.steelSeries, "Apex Pro TKL")),
        KnownKeyboard(0x1038, 0x1618, .model(.steelSeries, "Apex 7 TKL")),
        KnownKeyboard(0x1038, 0x161A, .model(.steelSeries, "Apex 3")),
        KnownKeyboard(0x1038, 0x161C, .model(.steelSeries, "Apex 5")),
        KnownKeyboard(0x1038, 0x1620, .model(.steelSeries, "Apex 9 Mini")),
        KnownKeyboard(0x1038, 0x1622, .model(.steelSeries, "Apex 3 TKL")),
        KnownKeyboard(0x1038, 0x1628, .model(.steelSeries, "Apex Pro TKL (2023)")),
        KnownKeyboard(0x1038, 0x1630, .model(.steelSeries, "Apex Pro TKL (2023)"), .receiver),
        KnownKeyboard(0x1038, 0x1632, .model(.steelSeries, "Apex Pro TKL (2023)"), .receiver),
        KnownKeyboard(0x1038, 0x1634, .model(.steelSeries, "Apex 9 TKL")),
        KnownKeyboard(0x1038, 0x1640, .model(.steelSeries, "Apex Pro 3")),
        KnownKeyboard(0x1038, 0x1642, .model(.steelSeries, "Apex Pro TKL Gen 3")),
        KnownKeyboard(0x1038, 0x1644, .model(.steelSeries, "Apex Pro TKL Gen 3"), .receiver),
        KnownKeyboard(0x1038, 0x1646, .model(.steelSeries, "Apex Pro TKL Gen 3"), .receiver),
    ]

    /// OpenRGB `HyperXKeyboardController` and its issues (H for the Alloy Origins, M for the rest).
    /// HyperX belongs to HP now: newer keyboards use HP's vendor ID 0x03F0.
    static let hyperX: [KnownKeyboard] = [
        KnownKeyboard(0x0951, 0x16E5, .model(.hyperX, "Alloy Origins")),
        KnownKeyboard(0x03F0, 0x0591, .model(.hyperX, "Alloy Origins")),
        KnownKeyboard(0x0951, 0x16E6, .model(.hyperX, "Alloy Origins Core")),
        KnownKeyboard(0x0951, 0x1734, .model(.hyperX, "Alloy Origins 60")),
        KnownKeyboard(0x0951, 0x16BE, .model(.hyperX, "Alloy Elite RGB")),
    ]

    /// Sonix/EVision (Microdia 0C45) Redragon IDs, OpenRGB `EVisionKeyboardControllerDetect.cpp`
    /// and dokutan/rgb_keyboard (M-H). Redragon's SinoWealth keyboards share 258A:0049 (`shared`).
    static let redragon: [KnownKeyboard] = [
        KnownKeyboard(0x0C45, 0x5004, .brand(.redragon, models: ["K556 Devarajas", "K587 PRO", "K582 Surara",
                                                                  "K589 Shrapnel", "Mitra"])),
        KnownKeyboard(0x0C45, 0x5104, .model(.redragon, "K552 Kumara")),
        KnownKeyboard(0x0C45, 0x5204, .model(.redragon, "K550 Yama")),
    ]

    /// keylume / rk84-rgb-control (RK84, M-H) and rkcu (RK61, M).
    static let royalKludge: [KnownKeyboard] = [
        KnownKeyboard(0x258A, 0x00C8, .model(.royalKludge, "RK84")),
        KnownKeyboard(0x258A, 0x004A, .model(.royalKludge, "RK61")),
    ]

    /// IDs many brands share. 258A:0049 is SinoWealth's (20+ keyboards of 10+ brands: Redragon,
    /// Royal Kludge, Machenike…, OpenRGB issue 5951). 3151 is Rongyuan's platform (Akko,
    /// Epomaker, MonsGeek, Attack Shark…, sharkfin); 3151:4011 is its 2.4 GHz receiver.
    static let shared: [KnownKeyboard] = [
        KnownKeyboard(0x258A, 0x0049, .shared("SinoWealth")),
        KnownKeyboard(0x3151, 0x4002, .shared("Rongyuan")),
        KnownKeyboard(0x3151, 0x4003, .shared("Rongyuan")),
        KnownKeyboard(0x3151, 0x4015, .shared("Rongyuan")),
        KnownKeyboard(0x3151, 0x5030, .shared("Rongyuan")),
        KnownKeyboard(0x3151, 0x4011, .receiver(nil, "Rongyuan 2.4G"), .receiver),
    ]
}
