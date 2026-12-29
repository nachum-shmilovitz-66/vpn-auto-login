// The icon in the menu bar: an outline when no VPN is connected, filled when at least
// one is. Its tooltip says which. The rules have no state of their own:
// tests/run-tests.sh compiles this file and checks them.

import AppKit

enum MenuBarIcon {
    // filled only when connected: a login under way keeps the outline, and the tooltip says "connecting…"
    static let symbol = "key.icloud", filledSymbol = "key.icloud.fill"
    static let size = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)   // 26 x 19 points

    // one VPN app as the tooltip shows it
    struct VPN: Equatable {
        let app: String          // FortiClient, Check Point
        let connectedTo: String? // the connection's name
        var doing: String? = nil // "connecting…"
    }

    static func connected(_ vpns: [VPN]) -> Bool { vpns.contains { $0.connectedTo != nil } }

    // one short line per VPN app; `note` is something the user should know, or nil
    static func toolTip(_ vpns: [VPN], note: String?) -> String {
        let lines = vpns.map { v in
            v.app + ": " + (v.connectedTo.map { "connected to " + $0 } ?? v.doing ?? "not connected")
        }
        return (lines.isEmpty ? ["VPN Auto Login"] : lines).joined(separator: "\n") + (note.map { "\n" + $0 } ?? "")
    }

    // no color of its own, like the other menu bar icons: macOS draws it black or white
    static func image(connected: Bool) -> NSImage? {
        let icon = NSImage(systemSymbolName: connected ? filledSymbol : symbol,
                           accessibilityDescription: connected ? "VPN Auto Login, connected" : "VPN Auto Login")?
            .withSymbolConfiguration(size)
        icon?.isTemplate = true
        return icon
    }
}
