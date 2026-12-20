import AppKit
import ApplicationServices

struct DesktopConsumer {
    let id: String
    let bundleIdentifier: String
    let label: String
    let screenDetail: String
}

let desktopConsumers = [
    DesktopConsumer(id: "code", bundleIdentifier: "com.arara.code", label: "launcher.code", screenDetail: "launcher.screen.code"),
    DesktopConsumer(id: "vibes", bundleIdentifier: "br.app.code.arara.vibes", label: "launcher.vibes", screenDetail: "launcher.screen.vibes"),
]
let desktopDownloadURL = URL(string: "https://code.app.br")!

func desktopApplicationDirectories(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
    [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
}

private func bundleIdentifier(_ bundle: URL) -> String? {
    guard let data = try? Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
    return plist["CFBundleIdentifier"] as? String
}

func installedDesktopConsumers(in directories: [URL], fallback: (String) -> URL? = { _ in nil }) -> [(DesktopConsumer, URL)] {
    var matches: [String: URL] = [:]
    for directory in directories {
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for item in items.sorted(by: { $0.path < $1.path }) where item.pathExtension == "app" {
            guard let id = bundleIdentifier(item), matches[id] == nil else { continue }
            matches[id] = item
        }
    }
    return desktopConsumers.compactMap { consumer in
        (matches[consumer.bundleIdentifier] ?? fallback(consumer.bundleIdentifier)).map { (consumer, $0) }
    }
}

func desktopHostApp(_ bundle: URL) -> URL? {
    let parent = bundle.deletingLastPathComponent()
    let contents = parent.deletingLastPathComponent()
    let host = contents.deletingLastPathComponent()
    return parent.lastPathComponent == "Helpers" && contents.lastPathComponent == "Contents" && host.pathExtension == "app" ? host : nil
}

func desktopRevealTarget(_ bundle: URL) -> URL {
    desktopHostApp(bundle) ?? bundle
}

func desktopInApplications(_ bundle: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
    desktopApplicationDirectories(home: home).map { $0.standardizedFileURL.path }.contains((desktopHostApp(bundle) ?? bundle).deletingLastPathComponent().standardizedFileURL.path)
}

func desktopCatalog(_ resources: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/locales"), languages: [String] = Locale.preferredLanguages) -> [String: String] {
    let locale = languages.first ?? "en"
    let language = locale.hasPrefix("pt") ? "pt" : locale.hasPrefix("es") ? "es" : "en"
    guard let data = try? Data(contentsOf: resources.appendingPathComponent("\(language).json")), let catalog = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
    return catalog
}

enum DesktopGrant: Int, CaseIterable {
    case accessibility
    case screen

    var title: String { self == .accessibility ? "launcher.accessibility" : "launcher.screen" }
    var allow: String { "\(title).allow" }
    var detail: String { self == .accessibility ? "launcher.accessibility.detail" : "launcher.screen.detail" }
    var pane: URL { URL(string: "x-apple.systempreferences:com.apple.preference.security?\(self == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture")")! }
    func repairArguments(bundle: String?, authorized: Bool) -> [String]? {
        guard !authorized, let bundle, bundle == "br.app.code.arara.desktop" else { return nil }
        return ["reset", self == .accessibility ? "Accessibility" : "ScreenCapture", bundle]
    }
    var granted: Bool { self == .accessibility ? AXIsProcessTrusted() : CGPreflightScreenCaptureAccess() }
}

enum DesktopSetupAction: Equatable {
    case reveal
    case open(DesktopGrant)
    case finish
}

struct DesktopSetupFlow {
    private(set) var isRunning = false
    private var current: DesktopGrant?

    mutating func start() {
        isRunning = true
        current = nil
    }

    mutating func advance(installed: Bool, granted: Set<DesktopGrant>, required: [DesktopGrant] = DesktopGrant.allCases) -> DesktopSetupAction? {
        guard isRunning else { return nil }
        guard installed else {
            isRunning = false
            return .reveal
        }
        guard let next = required.first(where: { !granted.contains($0) }) else {
            isRunning = false
            return .finish
        }
        guard current != next else { return nil }
        current = next
        return .open(next)
    }
}

final class DesktopDragCard: NSView, NSDraggingSource {
    let applicationURL: URL

    private let icon: NSImageView

    init(applicationURL: URL, instruction: String, destination: String) {
        self.applicationURL = applicationURL
        icon = NSImageView(image: DesktopBadge.logo ?? NSWorkspace.shared.icon(forFile: applicationURL.path))
        super.init(frame: .zero)
        let title = NSTextField(labelWithString: instruction)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = Self.accent
        let detail = NSTextField(labelWithString: destination)
        detail.font = .systemFont(ofSize: 13)
        let labels = NSStackView(views: [title, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        let arrow = NSImageView()
        arrow.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)
        arrow.symbolConfiguration = .init(pointSize: 19, weight: .bold)
        arrow.contentTintColor = Self.accent
        icon.imageScaling = .scaleProportionallyUpOrDown
        for view in [icon, labels, arrow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        let margin: CGFloat = 15
        let size = DesktopBadge.dock.width
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: size - 2 * DesktopBadge.inset),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            heightAnchor.constraint(equalToConstant: size + 2 * margin),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin + DesktopBadge.inset),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: DesktopBadge.inset + 12),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: arrow.leadingAnchor, constant: -8),
            arrow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(instruction + " " + destination)
    }

    private static let accent = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.50, green: 0.91, blue: 0.68, alpha: 1)
            : NSColor(srgbRed: 0.04, green: 0.39, blue: 0.23, alpha: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = DesktopBadge.outline(bounds)
        NSColor.systemGreen.withAlphaComponent(0.09).setFill()
        path.fill()
        path.setLineDash([5, 4], count: 2, phase: 0)
        Self.accent.withAlphaComponent(0.62).setStroke()
        path.stroke()
        let dock = icon.frame.insetBy(dx: -DesktopBadge.inset, dy: -DesktopBadge.inset)
        DesktopBadge.drawRing(in: dock, accent: Self.accent)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, frame.contains(point) else { return nil }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: applicationURL as NSURL)
        let point = convert(event.locationInWindow, from: nil)
        let size = icon.bounds.size
        let origin = NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        item.setDraggingFrame(NSRect(origin: origin, size: size), contents: icon.image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

final class DesktopLauncher: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let catalog: [String: String]
    private let consumers: [(DesktopConsumer, URL)]
    private var window: NSWindow?
    private var flow = DesktopSetupFlow()
    private var displayed: Set<DesktopGrant>?
    private var errorMessage: NSTextField?
    private var actions: [NSButton] = []
    private var opening = false
    private var installed = false
    private var timer: Timer?

    init(consumers: [(DesktopConsumer, URL)], catalog: [String: String] = desktopCatalog()) {
        self.consumers = Array(consumers.prefix(1))
        self.catalog = catalog
    }

    private func text(_ key: String) -> String { catalog[key] ?? key }

    private func label(_ value: String, style: NSFont.TextStyle, secondary: Bool = false) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: value)
        field.font = NSFont.preferredFont(forTextStyle: style)
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        return field
    }

    private func stack(_ views: [NSView], orientation: NSUserInterfaceLayoutOrientation = .vertical, spacing: CGFloat = 4) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = orientation
        stack.alignment = orientation == .vertical ? .leading : .top
        stack.spacing = spacing
        return stack
    }

    func contentView(installed: Bool, embedded: Bool, granted: Set<DesktopGrant>) -> NSStackView {
        let missing = DesktopGrant.allCases.filter { !granted.contains($0) }
        let current: DesktopGrant?
        var presentation = DesktopSetupFlow()
        presentation.start()
        if case .open(let grant) = presentation.advance(installed: installed, granted: granted) {
            current = grant
        } else {
            current = nil
        }
        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: Bundle.main.bundleURL.path))
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let header = stack([icon, label(text("desktop.name"), style: .headline)], orientation: .horizontal, spacing: 8)
        header.alignment = .centerY
        let progress = NSProgressIndicator()
        progress.isIndeterminate = false
        progress.controlSize = .small
        progress.maxValue = Double(installed ? DesktopGrant.allCases.count : DesktopGrant.allCases.count + 1)
        progress.doubleValue = installed ? min(progress.maxValue, progress.maxValue - Double(missing.count) + 0.5) : 0.5
        let title = current?.title ?? (installed ? "launcher.complete" : "launcher.install")
        progress.setAccessibilityLabel(text(title))
        var views: [NSView] = [header, progress, label(text(title), style: .title2)]
        actions = []
        func button(_ key: String, _ selector: Selector) -> NSButton {
            let button = NSButton(title: text(key), target: self, action: selector)
            button.bezelStyle = .rounded
            button.controlSize = .large
            actions.append(button)
            return button
        }
        if !installed {
            views.append(label(text(embedded ? "launcher.move.host" : "launcher.move"), style: .body, secondary: true))
            _ = button("launcher.reveal", #selector(reveal))
        } else if let current {
            let detail = current.detail
            views.append(label(text(detail), style: .body, secondary: true))
            views.append(DesktopDragCard(applicationURL: Bundle.main.bundleURL, instruction: text("launcher.drag"), destination: text("launcher.drag.destination")))
            let allow = button("launcher.settings", #selector(allow(_:)))
            allow.tag = current.rawValue
            allow.setAccessibilityLabel(text(current.allow))
            views.append(label(text("launcher.update"), style: .footnote, secondary: true))
            let repair = NSButton(title: text("launcher.repair"), target: self, action: #selector(repairPermission(_:)))
            repair.tag = current.rawValue
            repair.bezelStyle = .rounded
            views.append(repair)
            _ = button("launcher.reveal", #selector(revealHelper))
        }
        actions.first?.keyEquivalent = "\r"
        let failure = label(text("launcher.failed"), style: .footnote)
        failure.isHidden = true
        errorMessage = failure
        views.append(failure)
        let controls = stack(actions, orientation: .horizontal, spacing: 8)
        let content = stack(views + [controls], spacing: 12)
        content.edgeInsets = NSEdgeInsets(top: 12, left: 22, bottom: 22, right: 22)
        for view in views {
            view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -44).isActive = true
        }
        return content
    }

    func show() {
        installed = desktopInApplications(Bundle.main.bundleURL)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 10), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = text("desktop.name")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        refresh()
        if let frame = window.screen?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: frame.minX + 12, y: frame.maxY - 12))
        }
        window.makeKeyAndOrderFront(nil)
        if installed {
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.refresh() }
        }
    }

    private func refresh() {
        guard let window, !opening else { return }
        let granted = installed ? Set(DesktopGrant.allCases.filter(\.granted)) : []
        if displayed != granted {
            displayed = granted
            let content = contentView(installed: installed, embedded: desktopHostApp(Bundle.main.bundleURL) != nil, granted: granted)
            content.widthAnchor.constraint(equalToConstant: 400).isActive = true
            window.contentView = content
            window.setContentSize(content.fittingSize)
        }
        if case .open(let grant) = flow.advance(installed: installed, granted: granted) {
            openPermission(grant)
        }
    }

    @objc private func allow(_ sender: NSButton) {
        guard let grant = DesktopGrant(rawValue: sender.tag), !grant.granted else { refresh(); return }
        window?.orderFrontRegardless()
        flow.start()
        refresh()
    }

    private func openPermission(_ grant: DesktopGrant) {
        if !grant.granted {
            NSWorkspace.shared.open(grant.pane)
        }
    }

    @objc private func repairPermission(_ sender: NSButton) {
        guard installed, !opening, let grant = DesktopGrant(rawValue: sender.tag),
              let arguments = grant.repairArguments(bundle: Bundle.main.bundleIdentifier, authorized: grant.granted) else { refresh(); return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = arguments
        sender.isEnabled = false
        process.terminationHandler = { process in
            DispatchQueue.main.async {
                sender.isEnabled = true
                self.errorMessage?.isHidden = process.terminationStatus == 0
                self.openPermission(grant)
            }
        }
        do { try process.run() } catch {
            sender.isEnabled = true
            errorMessage?.isHidden = false
        }
    }

    @objc private func revealHelper() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([desktopRevealTarget(Bundle.main.bundleURL)])
    }

    @objc private func open(_ sender: NSButton) {
        guard !opening else { return }
        if installed && DesktopGrant.accessibility.granted { launch(restart: false) }
        else { refresh() }
    }

    @objc private func applyChanges() {
        launch(restart: true)
    }

    private func launch(restart: Bool) {
        guard !opening, let (consumer, url) = consumers.first else { return }
        opening = true
        errorMessage?.isHidden = true
        actions.forEach { $0.isEnabled = false }
        window?.standardWindowButton(.closeButton)?.isEnabled = false
        openDesktopConsumer(consumer, url, restart: restart) { success in
            if success { NSApp.terminate(nil); return }
            self.opening = false
            self.actions.forEach { $0.isEnabled = true }
            self.window?.standardWindowButton(.closeButton)?.isEnabled = true
            self.errorMessage?.isHidden = false
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        NSApp.terminate(nil)
    }
}

func runningDesktopConsumer(_ consumer: DesktopConsumer, _ url: URL) -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: consumer.bundleIdentifier).first {
        $0.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path && !$0.isTerminated
    }
}

func openDesktopConsumer(_ consumer: DesktopConsumer, _ url: URL, restart: Bool, completion: @escaping (Bool) -> Void) {
    func open() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            DispatchQueue.main.async { completion(app != nil && error == nil) }
        }
    }
    guard restart, let running = runningDesktopConsumer(consumer, url) else { open(); return }
    guard running.terminate() else { completion(false); return }
    let deadline = ProcessInfo.processInfo.systemUptime + 60
    Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { timer in
        if running.isTerminated {
            timer.invalidate()
            open()
        } else if ProcessInfo.processInfo.systemUptime >= deadline {
            timer.invalidate()
            completion(false)
        }
    }
}

func runDesktopLauncher() -> Never {
    let consumers: [(DesktopConsumer, URL)]
    if let host = desktopHostApp(Bundle.main.bundleURL), let owner = desktopConsumers.first(where: { $0.bundleIdentifier == bundleIdentifier(host) }) {
        consumers = [(owner, host)]
    } else {
        consumers = installedDesktopConsumers(in: desktopApplicationDirectories()) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }
    if consumers.isEmpty {
        NSWorkspace.shared.open(desktopDownloadURL)
        exit(0)
    }
    if desktopHostApp(Bundle.main.bundleURL) == nil,
       let host = consumers.first?.1 {
        let helper = host.appendingPathComponent("Contents/Helpers/Arara Desktop.app")
        if FileManager.default.fileExists(atPath: helper.appendingPathComponent("Contents/MacOS/arara-desktop").path) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.arguments = ["--permissions"]
            NSWorkspace.shared.openApplication(at: helper, configuration: configuration) { app, error in
                if app != nil && error == nil { exit(0) }
                DispatchQueue.main.async { runDesktopLauncherFallback(consumers) }
            }
            RunLoop.main.run()
            exit(0)
        }
    }
    runDesktopLauncherFallback(consumers)
}

private func runDesktopLauncherFallback(_ consumers: [(DesktopConsumer, URL)]) -> Never {
    let application = NSApplication.shared
    application.setActivationPolicy(.regular)
    let launcher = DesktopLauncher(consumers: consumers)
    application.delegate = launcher
    launcher.show()
    application.activate(ignoringOtherApps: true)
    application.run()
    exit(0)
}
