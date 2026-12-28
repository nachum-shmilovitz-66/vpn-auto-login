// The icon in the menu bar: without color when no VPN is connected, green when at least
// one is. Its tooltip says which. The rules have no state of their own:
// tests/run-tests.sh compiles this file and checks them.

import AppKit

enum MenuBarIcon {
    // an outline while nothing happens, filled when connected or while a login is under way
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

    static func image(connected: Bool, busy: Bool) -> NSImage? {
        guard let plain = NSImage(systemSymbolName: connected || busy ? filledSymbol : symbol,
                                  accessibilityDescription: "VPN Auto Login")?.withSymbolConfiguration(size) else { return nil }
        guard connected else {
            plain.isTemplate = true   // macOS draws it black or white, as the menu bar needs
            return plain
        }
        // drawn again whenever the menu bar turns light or dark
        let green = NSImage(size: plain.size, flipped: false) { box in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            // a layer of its own: only the shape gets the color, not what is behind it
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            plain.draw(in: box)
            (dark ? NSColor(srgbRed: 0.20, green: 0.84, blue: 0.35, alpha: 1)
                  : NSColor(srgbRed: 0.07, green: 0.54, blue: 0.18, alpha: 1)).set()
            box.fill(using: .sourceAtop)
            context.endTransparencyLayer()
            return true
        }
        green.isTemplate = false
        green.accessibilityDescription = "VPN Auto Login, connected"   // not by color alone
        return green
    }
}
