import AppKit

func record(_ kind: String) { print("\(kind):\(Date().timeIntervalSince1970):\(Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9)"); fflush(stdout) }
func argument(_ name: String) -> String? {
    guard let flag = CommandLine.arguments.firstIndex(of: name), CommandLine.arguments.count > flag + 1 else { return nil }
    return CommandLine.arguments[flag + 1]
}
final class Canvas: NSView {
    var typed = ""
    var scroll: CGFloat = 0
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); record("mouse_down") }
    override func mouseUp(with event: NSEvent) { record("mouse_up") }
    override func keyDown(with event: NSEvent) { typed += event.characters ?? ""; needsDisplay = true; record("key_down") }
    override func keyUp(with event: NSEvent) { record("key_up") }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains([.command, .shift]) && event.charactersIgnoringModifiers?.lowercased() == "g" { record("key_chord"); return true }
        return super.performKeyEquivalent(with: event)
    }
    override func scrollWheel(with event: NSEvent) { scroll += event.scrollingDeltaY; needsDisplay = true; record("scroll") }
    override func draw(_ dirtyRect: NSRect) { NSColor.windowBackgroundColor.setFill(); dirtyRect.fill(); NSColor.systemBlue.setFill(); NSRect(x: 40, y: 40 + scroll, width: 120, height: 80).fill(); (typed as NSString).draw(at: NSPoint(x: 20, y: 15), withAttributes: [.foregroundColor: NSColor.labelColor]) }
}
final class Fixture: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let field = NSTextField(string: "Initial")
    let delayed = NSButton(title: "Delayed fixture", target: nil, action: nil)
    let state = NSTextField(labelWithString: "Waiting")
    var preferences: NSBox?
    let progress = NSTextField(labelWithString: "")
    var preferencesWork: DispatchWorkItem?
    var preferencesNoise: Timer?
    var resetSignal: DispatchSourceSignal?
    func applicationWillFinishLaunching(_ notification: Notification) {
        let bar = NSMenu()
        let application = NSMenuItem(title: "Fixture", action: nil, keyEquivalent: "")
        bar.addItem(application)
        let menu = NSMenu(title: "Fixture")
        application.submenu = menu
        let preferences = menu.addItem(withTitle: "Fixture Settings", action: #selector(settings), keyEquivalent: ",")
        preferences.target = self
        let file = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        bar.addItem(file)
        file.submenu = NSMenu(title: "File")
        NSApp.mainMenu = bar
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 420), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Arara Desktop Fixture"
        field.frame = NSRect(x: 20, y: 350, width: 350, height: 28)
        field.setAccessibilityLabel("Fixture input")
        let button = NSButton(title: "Apply fixture", target: self, action: #selector(apply))
        button.frame = NSRect(x: 20, y: 300, width: 180, height: 30)
        let open = NSButton(title: "Open fixture dialog", target: self, action: #selector(openFile))
        open.frame = NSRect(x: 210, y: 275, width: 190, height: 22)
        state.frame = NSRect(x: 20, y: 250, width: 350, height: 24)
        state.setAccessibilityLabel("Fixture result")
        let password = NSSecureTextField(string: "fixture-secret")
        password.frame = NSRect(x: 210, y: 300, width: 160, height: 28)
        password.setAccessibilityLabel("Fixture protected")
        window.contentView!.addSubview(Canvas(frame: NSRect(x: 0, y: 0, width: 420, height: 240)))
        delayed.frame = NSRect(x: 20, y: 275, width: 180, height: 22)
        delayed.target = self
        delayed.action = #selector(finishBatch)
        delayed.isEnabled = false
        for view in [field, button, open, state, password, delayed] { window.contentView!.addSubview(view) }
        let openPreferences = NSButton(title: "Open preferences", target: self, action: #selector(showPreferences))
        openPreferences.frame = NSRect(x: 430, y: 380, width: 190, height: 30)
        let preferences = makePreferences()
        preferences.isHidden = true
        self.preferences = preferences
        progress.frame = NSRect(x: 430, y: 200, width: 190, height: 24)
        progress.setAccessibilityLabel("Fixture progress")
        for view in [openPreferences, preferences, progress] { window.contentView!.addSubview(view) }
        signal(SIGUSR1, SIG_IGN)
        resetSignal = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        resetSignal?.setEventHandler { [weak self] in self?.resetPreferences() }
        resetSignal?.resume()
        if CommandLine.arguments.contains("--large-tree") {
            for index in 0..<125 {
                let item = NSTextField(labelWithString: "Entry \(index)")
                item.frame = NSRect(x: 2, y: 2, width: 80, height: 12)
                window.contentView!.addSubview(item)
            }
        }
        record("fixture_ready")
        if let path = argument("--pid-file") { try? String(getpid()).write(toFile: path, atomically: true, encoding: .utf8) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func settings() { state.stringValue = "Settings opened" }
    @objc func apply() {
        state.stringValue = "Applied: \(field.stringValue)"
        delayed.isEnabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.delayed.isEnabled = true }
    }
    @objc func finishBatch() { state.stringValue = "Batch completed" }
    @objc func showPreferences() {
        record("preferences_requested")
        let options = (argument("--preferences-control").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? "").split(separator: " ").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let delay = max(0, options.first ?? 0)
        preferencesWork?.cancel()
        preferencesNoise?.invalidate()
        if options.count > 1 && options[1] > 0 {
            var tick = 0
            preferencesNoise = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
                tick += 1
                self?.progress.stringValue = "Loading \(tick)"
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if options.count < 2 || options[1] < 2 { self.preferencesNoise?.invalidate() }
            self.preferences?.isHidden = false
            record("preferences_shown")
        }
        preferencesWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay), execute: work)
    }
    func makePreferences() -> NSBox {
        let box = NSBox(frame: NSRect(x: 430, y: 230, width: 190, height: 130))
        box.title = "Fixture preferences"
        box.setAccessibilityIdentifier("fixture.preferences")
        box.setAccessibilityLabel("Fixture preferences")
        let save = NSButton(title: "Save preferences", target: self, action: #selector(savePreferences))
        save.frame = NSRect(x: 10, y: 20, width: 160, height: 30)
        box.contentView?.addSubview(save)
        return box
    }
    @objc func savePreferences() { record("preferences_saved") }
    func resetPreferences() {
        preferencesWork?.cancel()
        preferencesNoise?.invalidate()
        preferences?.isHidden = true
        progress.stringValue = ""
        record("preferences_reset")
    }
    @objc func openFile() {
        let panel = NSOpenPanel()
        if let path = argument("--pid-file") { panel.directoryURL = URL(fileURLWithPath: path).deletingLastPathComponent() }
        panel.beginSheetModal(for: window) { _ in record("dialog_closed") }
    }
}
let app = NSApplication.shared
let delegate = Fixture()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
