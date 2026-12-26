import AppKit

extension FinderAction {
    var menuSymbolName: String? {
        switch self {
        case .airDrop: nil
        case .terminal: "apple.terminal"
        case .copyPath: "doc.on.doc"
        case .newTextFile: "square.and.pencil"
        case .move: "tray.and.arrow.down"
        }
    }

    func menuImage() -> NSImage? {
        guard let symbolName = menuSymbolName else {
            return NSSharingService(named: .sendViaAirDrop)?.image
        }
        let style: FinderBadgeStyle
        switch self {
        case .airDrop:
            return nil
        case .terminal:
            style = FinderBadgeStyle(
                topHex: 0x3A3A3C, bottomHex: 0x1C1C1E, borderAlpha: 0.28, symbolName: symbolName)
        case .copyPath:
            style = FinderBadgeStyle(
                topHex: 0x5E5CE6, bottomHex: 0x4441C2, borderAlpha: 0.18, symbolName: symbolName)
        case .newTextFile:
            style = FinderBadgeStyle(
                topHex: 0x34C759, bottomHex: 0x209B42, borderAlpha: 0.16, symbolName: symbolName)
        case .move:
            style = FinderBadgeStyle(
                topHex: 0xFF9F0A, bottomHex: 0xDC7A00, borderAlpha: 0.18, symbolName: symbolName)
        }
        return style.render()
    }
}

private struct FinderBadgeStyle {
    let topHex: UInt32
    let bottomHex: UInt32
    let borderAlpha: CGFloat
    let symbolName: String

    func render() -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { bounds in
            let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
            let radius: CGFloat = 3.6
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

            if let gradient = NSGradient(starting: Self.color(bottomHex), ending: Self.color(topHex)) {
                gradient.draw(in: path, angle: 90)
            }

            // A subtle inner highlight keeps dark badges distinct against dark-mode menus.
            let innerRect = rect.insetBy(dx: 0.25, dy: 0.25)
            let innerPath = NSBezierPath(roundedRect: innerRect, xRadius: radius - 0.25, yRadius: radius - 0.25)
            NSColor.white.withAlphaComponent(borderAlpha).setStroke()
            innerPath.lineWidth = 0.5
            innerPath.stroke()

            let configuration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold, scale: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
            {
                let symbolSize = symbol.size
                let targetBox: CGFloat = 10
                let scale = min(targetBox / max(symbolSize.width, 1), targetBox / max(symbolSize.height, 1))
                let drawSize = NSSize(width: symbolSize.width * scale, height: symbolSize.height * scale)
                let drawRect = NSRect(
                    x: (bounds.width - drawSize.width) / 2,
                    y: (bounds.height - drawSize.height) / 2,
                    width: drawSize.width,
                    height: drawSize.height)
                symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func color(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1)
    }
}
