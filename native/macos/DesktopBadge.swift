import AppKit

enum DesktopBadge {
    static let radius: CGFloat = 21
    static let inset: CGFloat = 8
    static let height: CGFloat = 60
    static let dock = CGRect(x: 0, y: 0, width: height, height: height).insetBy(dx: inset, dy: inset)
    static var dockRadius: CGFloat { (Self.radius - Self.inset + dock.width / 2) / 2 }

    static var logo: NSImage? {
        Bundle.main.url(forResource: "arara", withExtension: "svg").flatMap { NSImage(contentsOf: $0) }
    }

    static func outline(_ bounds: CGRect) -> NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
    }

    static func drawRing(in dock: CGRect, accent: NSColor) {
        let ring = NSBezierPath(roundedRect: dock, xRadius: dockRadius, yRadius: dockRadius)
        NSColor.black.withAlphaComponent(0.36).setFill()
        ring.fill()
        accent.withAlphaComponent(0.52).setStroke()
        ring.stroke()
    }
}
