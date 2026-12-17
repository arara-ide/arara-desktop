import AppKit

final class NoticePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

func noticeFrame(screen: CGRect, content: CGSize, margin: CGFloat) -> CGRect {
    CGRect(x: screen.minX + margin, y: screen.minY + margin, width: content.width, height: content.height)
}

final class ControlNotice {
    static let shared = ControlNotice()
    static let fadeDuration = 0.25
    private var panel: NoticePanel?
    private var visible = false
    private var revision = 0

    private func build() -> NoticePanel? {
        if let panel { return panel }
        guard let text = desktopCatalog()["control.notice"], !text.isEmpty else { return nil }
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        let size = label.intrinsicContentSize
        let content = CGSize(width: ceil(size.width) + 32, height: ceil(size.height) + 18)
        let panel = NoticePanel(contentRect: CGRect(origin: .zero, size: content), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        let container = NSView(frame: CGRect(origin: .zero, size: content))
        container.addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: container.centerXAnchor), label.centerYAnchor.constraint(equalTo: container.centerYAnchor)])
        panel.contentView = background(for: container, radius: content.height / 2)
        self.panel = panel
        return panel
    }

    private func background(for container: NSView, radius: CGFloat) -> NSView {
        #if compiler(>=6.2) && !ARARA_LEGACY_APPKIT
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: container.frame)
            glass.cornerRadius = radius
            glass.tintColor = NSColor.black.withAlphaComponent(0.55)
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
        blur.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
        blur.addSubview(container)
        return blur
    }

    func show() {
        DispatchQueue.main.async {
            guard !self.visible else { return }
            guard let panel = self.build() else { return }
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
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            guard self.visible, let panel = self.panel else { finished.signal(); return }
            self.visible = false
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
