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

func applicationBundle(_ identifier: String, in directories: [URL]) -> URL? {
    for directory in directories {
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { continue }
        if let match = items.sorted(by: { $0.path < $1.path }).first(where: { $0.pathExtension == "app" && bundleIdentifier($0) == identifier }) { return match }
    }
    return nil
}

private func bundleIdentifier(_ bundle: URL) -> String? {
    guard let data = try? Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
    return plist["CFBundleIdentifier"] as? String
}

func installedDesktopConsumers(in directories: [URL], fallback: (String) -> URL? = { _ in nil }) -> [(DesktopConsumer, URL)] {
    desktopConsumers.compactMap { consumer in (applicationBundle(consumer.bundleIdentifier, in: directories) ?? fallback(consumer.bundleIdentifier)).map { (consumer, $0) } }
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
    var allowed: String { "\(title).allowed" }
    var allow: String { "\(title).allow" }
    var detail: String { self == .accessibility ? "launcher.accessibility.detail" : "launcher.screen.detail" }
    var pane: URL { URL(string: "x-apple.systempreferences:com.apple.preference.security?\(self == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture")")! }
    var granted: Bool { self == .accessibility ? AXIsProcessTrusted() : CGPreflightScreenCaptureAccess() }

    func request() -> Bool {
        switch self {
        case .accessibility: return AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .screen: return CGRequestScreenCaptureAccess()
        }
    }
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

private final class DesktopTimelineMarker: NSView {
    private let position: Int
    private let count: Int

    init(position: Int, count: Int) {
        self.position = position
        self.count = count
        super.init(frame: .zero)
        setAccessibilityElement(false)
        widthAnchor.constraint(equalToConstant: 24).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: 12)
        NSColor.separatorColor.setFill()
        let top: CGFloat = position == 1 ? center.y : 0
        let bottom = position == count ? center.y : bounds.maxY
        NSRect(x: center.x - 0.5, y: top, width: 1, height: max(0, bottom - top)).fill()
        NSColor.controlBackgroundColor.setFill()
        let circle = NSBezierPath(ovalIn: NSRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20))
        circle.fill()
        NSColor.separatorColor.setStroke()
        circle.stroke()
        let number = NSAttributedString(string: position.formatted(), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ])
        let size = number.size()
        number.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
    }
}

final class DesktopLauncher: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let catalog: [String: String]
    private let consumers: [(DesktopConsumer, URL)]
    private var window: NSWindow?
    private var rows: [DesktopGrant: NSButton] = [:]
    private var flow = DesktopSetupFlow()
    private var errorMessage: NSTextField?
    private var actions: [NSButton] = []
    private var opening = false
    private var completion: NSTextField?
    private var installed = false
    private var prompted: Set<DesktopGrant> = []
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

    private func step(_ title: String, detail: String, action: NSButton, position: Int, count: Int) -> NSView {
        let marker = DesktopTimelineMarker(position: position, count: count)
        let description = label(text(detail), style: .callout, secondary: true)
        let body = stack([label(text(title), style: .headline), description])
        body.edgeInsets = NSEdgeInsets(top: 3, left: 0, bottom: position == count ? 0 : 16, right: 0)
        let row = stack([marker, body, action], orientation: .horizontal, spacing: 12)
        NSLayoutConstraint.activate([
            marker.heightAnchor.constraint(equalTo: row.heightAnchor),
            action.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            description.widthAnchor.constraint(equalTo: body.widthAnchor),
        ])
        return row
    }

    private func stepButton(_ key: String, action: Selector) -> NSButton {
        let button = NSButton(title: "", target: self, action: action)
        button.bezelStyle = .rounded
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)
        button.setAccessibilityLabel(text(key))
        button.toolTip = text(key)
        button.widthAnchor.constraint(equalToConstant: 36).isActive = true
        return button
    }

    private func permissionRow(_ grant: DesktopGrant, position: Int, count: Int) -> NSView {
        let button = stepButton(grant.allow, action: #selector(allow(_:)))
        button.tag = grant.rawValue
        rows[grant] = button
        let detail = grant == .screen ? consumers.first?.0.screenDetail ?? grant.detail : grant.detail
        return step(grant.title, detail: detail, action: button, position: position, count: count)
    }

    func contentView(installed: Bool, embedded: Bool) -> NSStackView {
        let icon = NSImageView(image: NSApplication.shared.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 52), icon.heightAnchor.constraint(equalToConstant: 52)])
        let summary = label(text("launcher.summary"), style: .callout, secondary: true)
        let heading = stack([label(text("desktop.name"), style: .title1), summary])
        let header = stack([icon, heading], orientation: .horizontal, spacing: 12)
        header.alignment = .centerY
        var steps: [NSView] = []
        let count = DesktopGrant.allCases.count + (installed ? 0 : 1)
        if !installed {
            let reveal = stepButton("launcher.reveal", action: #selector(reveal))
            steps.append(step("launcher.install", detail: embedded ? "launcher.move.host" : "launcher.move", action: reveal, position: 1, count: count))
        }
        for grant in DesktopGrant.allCases {
            steps.append(permissionRow(grant, position: steps.count + 1, count: count))
        }
        let timeline = stack(steps, spacing: 0)
        let recovery = label(text("launcher.update"), style: .footnote, secondary: true)
        let permissions = stack([timeline, recovery], spacing: 12)
        let buttons = consumers.enumerated().map { index, item -> NSButton in
            let button = NSButton(title: text(item.0.label), target: self, action: #selector(open(_:)))
            button.tag = index
            button.bezelStyle = .rounded
            return button
        }
        actions = buttons
        buttons.first?.keyEquivalent = "\r"
        let restart = label(text("launcher.restart"), style: .footnote, secondary: true)
        restart.isHidden = true
        if let (consumer, url) = consumers.first, consumer.id == "code", runningDesktopConsumer(consumer, url) != nil {
            restart.isHidden = false
            let apply = NSButton(title: text("launcher.apply"), target: self, action: #selector(applyChanges))
            apply.bezelStyle = .rounded
            actions.append(apply)
        }
        let failure = label(text("launcher.failed"), style: .footnote)
        failure.isHidden = true
        errorMessage = failure
        let done = label(text("launcher.complete"), style: .headline)
        done.isHidden = true
        completion = done
        let controls = stack(actions, orientation: .horizontal, spacing: 8)
        let footer = stack([done, restart, failure, controls], spacing: 8)
        let divider = NSBox()
        divider.boxType = .separator
        let content = stack([header, permissions, divider, footer], spacing: 16)
        content.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        NSLayoutConstraint.activate([
            header.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -48),
            summary.widthAnchor.constraint(equalTo: heading.widthAnchor),
            heading.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            permissions.widthAnchor.constraint(equalTo: header.widthAnchor),
            timeline.widthAnchor.constraint(equalTo: permissions.widthAnchor),
            recovery.widthAnchor.constraint(equalTo: permissions.widthAnchor),
            divider.widthAnchor.constraint(equalTo: permissions.widthAnchor),
            footer.widthAnchor.constraint(equalTo: permissions.widthAnchor),
            restart.widthAnchor.constraint(equalTo: footer.widthAnchor),
            failure.widthAnchor.constraint(equalTo: footer.widthAnchor),
        ] + steps.map { $0.widthAnchor.constraint(equalTo: timeline.widthAnchor) })
        return content
    }

    func show() {
        let bundle = Bundle.main.bundleURL
        installed = desktopInApplications(bundle)
        let content = contentView(installed: installed, embedded: desktopHostApp(bundle) != nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 10), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = text("desktop.name")
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = content
        content.widthAnchor.constraint(equalToConstant: 440).isActive = true
        self.window = window
        refresh()
        window.center()
        window.makeKeyAndOrderFront(nil)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        let granted = Set(DesktopGrant.allCases.filter(\.granted))
        for (grant, button) in rows {
            let allowed = granted.contains(grant)
            guard button.isEnabled == allowed else { continue }
            let key = allowed ? grant.allowed : grant.allow
            button.image = NSImage(systemSymbolName: allowed ? "checkmark" : "arrow.up.right", accessibilityDescription: nil)
            button.setAccessibilityLabel(text(key))
            button.toolTip = text(key)
            button.isEnabled = !allowed
        }
        let complete = installed && granted.count == DesktopGrant.allCases.count
        completion?.isHidden = !complete
        switch flow.advance(installed: installed, granted: granted, required: [.accessibility]) {
        case .reveal: reveal()
        case .open(let grant): openPermission(grant)
        case .finish:
            window?.level = .normal
            window?.collectionBehavior = []
            launch(restart: false)
        case nil: break
        }

    }

    private func startSetup() {
        guard let window else { return }
        if let screen = window.screen ?? NSScreen.main {
            let frame = screen.visibleFrame
            window.setFrameTopLeftPoint(NSPoint(x: frame.minX + 12, y: frame.maxY - 12))
        }
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.orderFrontRegardless()
        flow.start()
        refresh()
    }

    @objc private func allow(_ sender: NSButton) {
        guard let grant = DesktopGrant(rawValue: sender.tag), !grant.granted else { return }
        openPermission(grant)
    }

    private func openPermission(_ grant: DesktopGrant) {
        if prompted.insert(grant).inserted {
            _ = grant.request()
        }
        if !grant.granted {
            NSWorkspace.shared.open(grant.pane)
        }
    }

    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([desktopRevealTarget(Bundle.main.bundleURL)])
    }

    @objc private func open(_ sender: NSButton) {
        guard !opening else { return }
        if installed && DesktopGrant.accessibility.granted { launch(restart: false) }
        else { startSetup() }
    }

    @objc private func applyChanges() {
        flow = DesktopSetupFlow()
        window?.level = .normal
        window?.collectionBehavior = []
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
    var consumers = installedDesktopConsumers(in: desktopApplicationDirectories()) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    if let host = desktopHostApp(Bundle.main.bundleURL), let owner = desktopConsumers.first(where: { $0.bundleIdentifier == bundleIdentifier(host) }) {
        consumers = [(owner, host)]
    }
    if consumers.isEmpty {
        NSWorkspace.shared.open(desktopDownloadURL)
        exit(0)
    }
    let application = NSApplication.shared
    application.setActivationPolicy(.regular)
    let launcher = DesktopLauncher(consumers: consumers)
    application.delegate = launcher
    launcher.show()
    application.activate(ignoringOtherApps: true)
    application.run()
    exit(0)
}
