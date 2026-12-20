import AppKit
import CoreImage
import QuartzCore

final class NoticePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

func noticeFrame(screen: CGRect, content: CGSize, margin: CGFloat) -> CGRect {
    CGRect(x: screen.minX + margin, y: screen.minY + margin, width: content.width, height: content.height)
}

final class NoticeContent: NSView {
    let dock = DesktopBadge.dock
    private let detail = NSTextField(labelWithString: "")
    private var activityTitle: String?
    private weak var outgoing: NSTextField?
    private var textRevision = 0
    private let active: String
    private let paused: String
    private let icon = NSImageView()
    private var softenedLogo: NSImage?
    private var transition: Timer?
    private(set) var pauseProgress: CGFloat = 0
    var waiting = false {
        didSet {
            guard waiting != oldValue else { return }
            refreshDetail(animated: true)
            transition?.invalidate()
            let start = pauseProgress
            let end: CGFloat = waiting ? 1 : 0
            guard start != end, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                update(end)
                return
            }
            let began = ProcessInfo.processInfo.systemUptime
            let duration = (waiting ? 0.22 : 0.36) * abs(end - start)
            transition = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / duration)
                self.update(start + (end - start) * t * t * (3 - 2 * t))
                if t >= 1 { timer.invalidate() }
            }
        }
    }

    init(text: String, catalog: [String: String]) {
        active = catalog["control.active"] ?? text
        paused = catalog["control.waiting"] ?? active
        let title = NSTextField(labelWithString: catalog["desktop.name"] ?? text)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .white
        detail.font = .systemFont(ofSize: 12, weight: .regular)
        detail.textColor = NSColor.white.withAlphaComponent(0.79)
        detail.stringValue = active
        super.init(frame: CGRect(x: 0, y: 0, width: 312, height: DesktopBadge.height))
        setAccessibilityLabel(text)
        for (label, y) in [(title, CGFloat(31)), (detail, CGFloat(13))] {
            label.maximumNumberOfLines = 1
            label.cell?.usesSingleLineMode = true
            label.lineBreakMode = .byTruncatingTail
            let left = dock.maxX + DesktopBadge.inset
            label.frame = CGRect(x: left, y: y, width: bounds.width - left - 48, height: ceil(label.intrinsicContentSize.height))
            addSubview(label)
        }
        if let logo = DesktopBadge.logo {
            icon.image = logo
            icon.frame = dock.insetBy(dx: DesktopBadge.inset, dy: DesktopBadge.inset)
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.setAccessibilityElement(false)
            addSubview(icon)
            var rect = CGRect(origin: .zero, size: icon.frame.size)
            if let source = logo.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                let input = CIImage(cgImage: source)
                let radius = 0.95 * input.extent.width / icon.frame.width
                let filtered = input.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.55])
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
                if let result = CIContext().createCGImage(filtered, from: input.extent) {
                    softenedLogo = NSImage(cgImage: result, size: icon.frame.size)
                }
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    func setActivity(_ title: String?, animated: Bool) {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        activityTitle = trimmed.flatMap { value in
            guard !value.isEmpty, value.utf16.count <= 96,
                  value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return nil }
            return value
        }
        refreshDetail(animated: animated)
    }

    private func refreshDetail(animated: Bool) {
        let next = waiting ? paused : activityTitle ?? active
        guard detail.stringValue != next else { return }
        textRevision += 1
        outgoing?.removeFromSuperview()
        outgoing = nil
        detail.layer?.removeAnimation(forKey: "status")
        detail.layer?.filters = nil
        let previous = detail.stringValue
        detail.stringValue = next
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let ghost = NSTextField(labelWithString: previous)
        ghost.font = detail.font
        ghost.textColor = detail.textColor
        ghost.frame = detail.frame
        ghost.maximumNumberOfLines = detail.maximumNumberOfLines
        ghost.cell?.usesSingleLineMode = true
        ghost.lineBreakMode = detail.lineBreakMode
        ghost.setAccessibilityElement(false)
        addSubview(ghost)
        outgoing = ghost
        animateText(ghost, entering: false)
        animateText(detail, entering: true)
    }

    private func animateText(_ label: NSTextField, entering: Bool) {
        label.wantsLayer = true
        guard let layer = label.layer else { return }
        if let filter = CIFilter(name: "CIGaussianBlur") {
            filter.name = "statusBlur"
            filter.setValue(0, forKey: kCIInputRadiusKey)
            layer.filters = [filter]
        }
        let group = CAAnimationGroup()
        group.duration = entering ? 0.32 : 0.20
        group.timingFunction = entering ? CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1) : CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
        let direction: CGFloat = layer.isGeometryFlipped ? -1 : 1
        let values: [(String, CGFloat, CGFloat)] = [
            ("opacity", 0, 1),
            ("transform.translation.y", entering ? -6 * direction : 6 * direction, 0),
            ("filters.statusBlur.inputRadius", 2, 0)
        ]
        group.animations = values.map { key, hidden, visible in
            let animation = CABasicAnimation(keyPath: key)
            animation.duration = group.duration
            animation.fromValue = entering ? hidden : visible
            animation.toValue = entering ? visible : hidden
            return animation
        }
        if !entering {
            group.isRemovedOnCompletion = false
            group.fillMode = .forwards
        }
        layer.add(group, forKey: "status")
        let revision = textRevision
        DispatchQueue.main.asyncAfter(deadline: .now() + group.duration) { [weak self, weak label] in
            guard self?.textRevision == revision else { return }
            if !entering { label?.removeFromSuperview(); return }
            label?.layer?.removeAnimation(forKey: "status")
            label?.layer?.filters = nil
        }
    }

    private func update(_ value: CGFloat) {
        pauseProgress = value
        if softenedLogo != nil { icon.alphaValue = 1 - value }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let green = NSColor(srgbRed: 0.32, green: 0.94, blue: 0.67, alpha: 1)
        let accent = green.blended(withFraction: pauseProgress, of: .systemOrange) ?? green
        let outline = DesktopBadge.outline(bounds)
        NSGradient(starting: accent.withAlphaComponent(0.11), ending: NSColor.black.withAlphaComponent(0.08))?.draw(in: outline, angle: 0)
        NSColor.white.withAlphaComponent(0.09).setStroke()
        outline.stroke()
        DesktopBadge.drawRing(in: dock, accent: accent)
        softenedLogo?.draw(in: icon.frame, from: .zero, operation: .sourceOver, fraction: pauseProgress)
        let heights: [CGFloat] = [6, 13, 19, 11, 7]
        let activeFraction = 1 - pauseProgress
        let center = bounds.maxX - 25
        accent.setFill()
        for (i, fullHeight) in heights.enumerated() {
            let offset = CGFloat(i - 2)
            let height = fullHeight * activeFraction + (i.isMultiple(of: 2) ? 0 : 14 * pauseProgress)
            guard height > 0 else { continue }
            let x = center + offset * (3 + activeFraction)
            NSBezierPath(roundedRect: CGRect(x: x - 1.25, y: bounds.midY - height / 2, width: 2.5, height: height), xRadius: 1.25, yRadius: 1.25).fill()
        }
    }
}

final class ControlNotice {
    static let shared = ControlNotice()
    static let fadeDuration = 0.25
    static let idleDuration: TimeInterval = 15
    private var idle: Timer?

    func beginUse() {
        DispatchQueue.main.async {
            self.idle?.invalidate()
            self.idle = nil
        }
    }

    func endUse(after interval: TimeInterval = idleDuration, onIdle: @escaping () -> Void) {
        DispatchQueue.main.async {
            self.idle?.invalidate()
            guard self.visible else { return }
            self.idle = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { _ in
                self.hide()
                onIdle()
            }
        }
    }
    private var panel: NoticePanel?
    private var visible = false
    private var revision = 0

    private var contentView: NoticeContent?

    func dockPoint(waiting: Bool) -> CGPoint? {
        guard visible, let panel, let view = contentView, let primary = NSScreen.screens.first else { return nil }
        view.waiting = waiting
        let center = panel.convertPoint(toScreen: view.convert(CGPoint(x: view.dock.midX - 5, y: view.dock.midY + 7), to: nil))
        return CGPoint(x: center.x, y: primary.frame.maxY - center.y)
    }

    private func build() -> NoticePanel? {
        if let panel { return panel }
        let catalog = desktopCatalog()
        guard let text = catalog["control.notice"], !text.isEmpty else { return nil }
        let container = NoticeContent(text: text, catalog: catalog)
        contentView = container
        let content = container.frame.size
        let panel = NoticePanel(contentRect: CGRect(origin: .zero, size: content), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.contentView = background(for: container, radius: DesktopBadge.radius)
        self.panel = panel
        return panel
    }

    private func background(for container: NSView, radius: CGFloat) -> NSView {
        #if compiler(>=6.2) && !ARARA_LEGACY_APPKIT
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: container.frame)
            glass.cornerRadius = radius
            glass.style = .regular
            glass.contentView = container
            return glass
        }
        #endif
        let blur = NSVisualEffectView(frame: container.frame)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = radius
        blur.layer?.masksToBounds = true
        blur.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
        blur.addSubview(container)
        return blur
    }

    func show(activityTitle: String? = nil) {
        DispatchQueue.main.async {
            guard let panel = self.build() else { return }
            if !self.visible || activityTitle != nil {
                self.contentView?.setActivity(activityTitle, animated: self.visible)
            }
            guard !self.visible else { return }
            self.visible = true
            self.revision += 1
            let screen = (NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
            panel.setFrame(noticeFrame(screen: screen, content: panel.frame.size, margin: 16), display: false)
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : ControlNotice.fadeDuration
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide(wait: Bool = false) {
        beginUse()
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            guard self.visible, let panel = self.panel else { finished.signal(); return }
            self.visible = false
            self.contentView?.waiting = false
            self.revision += 1
            let revision = self.revision
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : ControlNotice.fadeDuration
                panel.animator().alphaValue = 0
            } completionHandler: {
                if self.revision == revision { panel.orderOut(nil) }
                finished.signal()
            }
        }
        if wait { _ = finished.wait(timeout: .now() + ControlNotice.fadeDuration + 0.2) }
    }
}
