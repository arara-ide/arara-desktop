import AppKit
import ApplicationServices

struct DesktopConsumer {
    let id: String
    let bundleIdentifier: String
    let label: String
}

let desktopConsumers = [
    DesktopConsumer(id: "code", bundleIdentifier: "com.arara.code", label: "launcher.code"),
    DesktopConsumer(id: "vibes", bundleIdentifier: "br.app.code.arara.vibes", label: "launcher.vibes"),
]
let desktopDownloadURL = URL(string: "https://arara.code.app.br")!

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

final class DesktopLauncher: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let catalog = desktopCatalog()
    private let consumers: [(DesktopConsumer, URL)]
    private var window: NSWindow?
    private var rows: [DesktopGrant: (NSTextField, NSButton)] = [:]
    private var prompted: Set<DesktopGrant> = []
    private var timer: Timer?

    init(consumers: [(DesktopConsumer, URL)]) {
        self.consumers = consumers
    }

    private func text(_ key: String) -> String { catalog[key] ?? key }

    private func label(_ value: String, style: NSFont.TextStyle, secondary: Bool = false, width: CGFloat = 472) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: value)
        field.font = NSFont.preferredFont(forTextStyle: style)
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        field.preferredMaxLayoutWidth = width
        return field
    }

    private func permissionRow(_ grant: DesktopGrant) -> NSView {
        let texts = NSStackView(views: [label(text(grant.title), style: .headline, width: 340), label(text(grant.detail), style: .callout, secondary: true, width: 340)])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        let status = label("", style: .callout, secondary: true)
        let button = NSButton(title: text("launcher.allow"), target: self, action: #selector(allow(_:)))
        button.tag = grant.rawValue
        button.bezelStyle = .rounded
        rows[grant] = (status, button)
        let row = NSStackView(views: [texts, NSView(), status, button])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row
    }

    func show() {
        let icon = NSImageView(image: NSApplication.shared.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 64), icon.heightAnchor.constraint(equalToConstant: 64)])
        var views: [NSView] = [icon, label(text("desktop.name"), style: .title1), label(text("launcher.summary"), style: .body, secondary: true), label(text("launcher.permissions"), style: .headline)]
        if !desktopInApplications(Bundle.main.bundleURL) {
            let reveal = NSButton(title: text("launcher.reveal"), target: self, action: #selector(reveal))
            reveal.bezelStyle = .rounded
            let hint = NSStackView(views: [label(text("launcher.move"), style: .callout), reveal])
            hint.orientation = .vertical
            hint.alignment = .leading
            hint.spacing = 8
            views.append(hint)
        }
        let rows = DesktopGrant.allCases.map(permissionRow)
        views += rows
        views.append(label(text("launcher.update"), style: .footnote, secondary: true))
        views.append(label(text("launcher.open"), style: .headline))
        let buttons = consumers.enumerated().map { index, item -> NSButton in
            let button = NSButton(title: text(item.0.label), target: self, action: #selector(open(_:)))
            button.tag = index
            button.bezelStyle = .rounded
            button.controlSize = .large
            if index == 0 { button.keyEquivalent = "\r" }
            return button
        }
        let actions = NSStackView(views: buttons)
        actions.orientation = .horizontal
        actions.spacing = 12
        views.append(actions)
        let content = NSStackView(views: views)
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        content.translatesAutoresizingMaskIntoConstraints = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 10), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = text("desktop.name")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = content
        NSLayoutConstraint.activate([content.widthAnchor.constraint(equalToConstant: 520)] + rows.map { $0.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -48) })
        refresh()
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        for (grant, row) in rows {
            let granted = grant.granted
            row.0.stringValue = granted ? text("launcher.allowed") : ""
            row.1.isHidden = granted
        }
    }

    @objc private func allow(_ sender: NSButton) {
        guard let grant = DesktopGrant(rawValue: sender.tag) else { return }
        sender.isEnabled = false
        defer { sender.isEnabled = true; refresh() }
        if prompted.contains(grant) { NSWorkspace.shared.open(grant.pane); return }
        prompted.insert(grant)
        _ = grant.request()
    }

    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([desktopRevealTarget(Bundle.main.bundleURL)])
    }

    @objc private func open(_ sender: NSButton) {
        guard consumers.indices.contains(sender.tag) else { return }
        sender.isEnabled = false
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: consumers[sender.tag].1, configuration: configuration) { _, error in
            DispatchQueue.main.async { if error == nil { NSApp.terminate(nil) } else { sender.isEnabled = true } }
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        NSApp.terminate(nil)
    }
}

func runDesktopLauncher() -> Never {
    let consumers = installedDesktopConsumers(in: desktopApplicationDirectories()) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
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
