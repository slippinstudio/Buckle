import AppKit

@main
enum FinderMenuIconCheck {
    static func main() {
        let actions: [FinderAction] = [.terminal, .copyPath, .move, .newTextFile]
        var rendered = Set<Data>()
        for action in actions {
            guard let symbolName = action.menuSymbolName,
                NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil
            else { preconditionFailure("Missing SF Symbol for \(action)") }
            guard let menuImage = action.menuImage() else {
                preconditionFailure("Could not render menu icon for \(action)")
            }
            precondition(menuImage.isValid && !menuImage.isTemplate)
            precondition(menuImage.size == NSSize(width: 16, height: 16))
            guard
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { preconditionFailure("Cannot allocate bitmap") }
            rep.size = NSSize(width: 16, height: 16)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            menuImage.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
            NSGraphicsContext.restoreGraphicsState()
            guard let png = rep.representation(using: .png, properties: [:]), !png.isEmpty else {
                preconditionFailure("Menu icon did not render PNG data for \(action)")
            }
            rendered.insert(png)
        }
        precondition(rendered.count == actions.count, "All four Finder menu icons must render distinct images")
        print("Four programmatic SF Symbol Finder menu icons render cleanly at 16pt/32px.")
    }
}
