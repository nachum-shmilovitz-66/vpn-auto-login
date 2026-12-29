// The icon in the menu bar: an outline when no VPN is connected, filled when at least
// one is. Its tooltip says which. The rules have no state of their own:
// tests/run-tests.sh compiles this file and checks them.

import AppKit

enum MenuBarIcon {
    // filled only when connected: a login under way keeps the outline, and the tooltip says "connecting…"
    static let symbol = "bolt.shield", filledSymbol = "bolt.shield.fill"
    // the same as FortiClient's own icon, which is often next to it
    static let size = NSSize(width: 17, height: 17), shapeSize = NSSize(width: 14, height: 17)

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
        guard let symbol = NSImage(systemSymbolName: connected ? filledSymbol : symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 32, weight: .medium)),
              let drawn = shape(of: symbol) else { return nil }
        // the shape itself gets the size, without the empty space a symbol has around it
        let x = shapeSize.width / drawn.width, y = shapeSize.height / drawn.height
        let place = NSRect(x: (size.width - shapeSize.width) / 2 - drawn.minX * x, y: (size.height - shapeSize.height) / 2 - drawn.minY * y,
                           width: symbol.size.width * x, height: symbol.size.height * y)
        let icon = NSImage(size: size, flipped: false) { _ in symbol.draw(in: place); return true }
        icon.isTemplate = true
        icon.accessibilityDescription = connected ? "VPN Auto Login, connected" : "VPN Auto Login"
        return icon
    }

    // where a picture has something drawn, in its own points
    static func shape(of image: NSImage) -> NSRect? {
        let scale = 4, wide = Int(image.size.width) * scale, high = Int(image.size.height) * scale
        guard let map = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: map) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: wide, height: high))
        NSGraphicsContext.restoreGraphicsState()
        var left = wide, right = -1, top = high, bottom = -1
        for x in 0..<wide { for y in 0..<high where (map.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
            left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
        } }
        guard right >= left, bottom >= top else { return nil }
        let k = CGFloat(scale)
        return NSRect(x: CGFloat(left) / k, y: CGFloat(high - 1 - bottom) / k, width: CGFloat(right - left + 1) / k, height: CGFloat(bottom - top + 1) / k)
    }
}
