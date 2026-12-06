import AppKit

enum TabletIcon {
    static func image(tint: NSColor?) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let ink = tint ?? .black
        let image = NSImage(size: size, flipped: false) { bounds in
            let body = NSBezierPath(
                roundedRect: NSRect(x: bounds.midX - 5.75, y: bounds.midY - 7.5, width: 11.5, height: 15),
                xRadius: 2.25,
                yRadius: 2.25
            )
            ink.setStroke()
            body.lineWidth = 1.6
            body.stroke()

            ink.setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.midX - 0.7, y: bounds.midY + 4.4, width: 1.4, height: 1.4)).fill()
            NSBezierPath(
                roundedRect: NSRect(x: bounds.midX - 2.1, y: bounds.midY - 5.65, width: 4.2, height: 1.15),
                xRadius: 0.575,
                yRadius: 0.575
            ).fill()
            return true
        }
        image.isTemplate = tint == nil
        return image
    }
}
