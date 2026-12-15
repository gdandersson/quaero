import AppKit

enum MenuBarIcon {
    static let ready = make(searching: false)
    static let searching = make(searching: true)

    private static func make(searching: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let mark = NSBezierPath()
            mark.lineWidth = 1.5
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round

            // Scan corners, mirrored across the center of the image.
            for x in [2.5, 15.5] {
                for y in [2.5, 15.5] {
                    let inwardX: CGFloat = x < 9 ? 3 : -3
                    let inwardY: CGFloat = y < 9 ? 3 : -3
                    mark.move(to: NSPoint(x: x, y: y + inwardY))
                    mark.line(to: NSPoint(x: x, y: y))
                    mark.line(to: NSPoint(x: x + inwardX, y: y))
                }
            }

            // The caret and the lines it completes use the same motif as the app icon.
            mark.move(to: NSPoint(x: 5.25, y: 12.5))
            mark.line(to: NSPoint(x: 8, y: 12.5))
            mark.move(to: NSPoint(x: 6.625, y: 12.5))
            mark.line(to: NSPoint(x: 6.625, y: 5.5))
            mark.move(to: NSPoint(x: 5.25, y: 5.5))
            mark.line(to: NSPoint(x: 8, y: 5.5))

            if searching {
                for x in [9.5, 11.6, 13.7] {
                    NSBezierPath(ovalIn: NSRect(x: x - 0.7, y: 8.3, width: 1.4, height: 1.4)).fill()
                }
            } else {
                mark.move(to: NSPoint(x: 9.5, y: 10.1))
                mark.line(to: NSPoint(x: 13.5, y: 10.1))
                mark.move(to: NSPoint(x: 9.5, y: 7.9))
                mark.line(to: NSPoint(x: 12, y: 7.9))
            }
            mark.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = searching ? "Quaero is searching" : "Quaero"
        return image
    }
}
