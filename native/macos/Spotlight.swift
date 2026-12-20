import AppKit
import ApplicationServices

private let spotlightID = "com.apple.Spotlight"
private let spotlightPath = "/System/Library/CoreServices/Spotlight.app"

private func checkSwitch() throws {
    if activity.waiting() {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let previous = spotlightField()
        let query = previous.map { string($0.1, kAXValueAttribute) }
        try waitForUser()
        if let (owner, field) = previous {
            guard let (pid, current) = spotlightField(), owner == pid, CFEqual(current, field),
                  string(current, kAXValueAttribute) == query else { throw DesktopFailure(code: "intervention") }
        } else if NSWorkspace.shared.frontmostApplication?.processIdentifier != front {
            throw DesktopFailure(code: "intervention")
        }
    }
    guard !isCancelled() else { throw DesktopFailure(code: "cancelled") }
    guard !sessionLocked() else { throw DesktopFailure(code: "session_locked") }
    guard CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else { throw DesktopFailure(code: "intervention") }
}

private func waitForSwitch<T>(_ timeout: Double, _ probe: () -> T?) throws -> T? {
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    repeat {
        try checkSwitch()
        if let result = probe() { return result }
        Thread.sleep(forTimeInterval: 0.02)
    } while ProcessInfo.processInfo.systemUptime < deadline
    return nil
}

private func spotlightKey(_ name: String, pid: pid_t? = nil, flags: CGEventFlags = [], valid: () -> Bool = { true }) throws {
    try checkSwitch()
    guard valid() else { throw DesktopFailure(code: "intervention") }
    guard let code = keyCodes[name], let events = desktopShortcutEvents(code, flags: flags) else { throw DesktopFailure(code: "failed") }
    for event in events { event.postDesktopEvent(to: pid) }
}

private func spotlightField() -> (pid_t, AXUIElement)? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: spotlightID).first(where: { $0.bundleURL?.path == spotlightPath }),
          let raw = try? focusedAttribute(app.processIdentifier, kAXFocusedUIElementAttribute),
          CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
    let field = raw as! AXUIElement
    var owner: pid_t = 0
    guard AXUIElementGetPid(field, &owner) == .success, owner == app.processIdentifier,
          string(field, kAXRoleAttribute) == kAXTextFieldRole, !secure(field),
          let active = attribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute), CFEqual(active, field) else { return nil }
    return (owner, field)
}

private func selectedApplication(_ field: AXUIElement, url: URL) -> Bool {
    guard let window = attribute(field, kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
    var queue = [window as! AXUIElement]
    var index = 0
    let deadline = ProcessInfo.processInfo.systemUptime + 0.08
    while index < queue.count && index < 36 && ProcessInfo.processInfo.systemUptime < deadline && !isCancelled() {
        let element = queue[index]
        index += 1
        AXUIElementSetMessagingTimeout(element, 0.05)
        if attribute(element, kAXSelectedAttribute) as? Bool == true,
           desktopSpotlightMatch(attribute(element, kAXURLAttribute) as? URL, url) { return true }
        for key in [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute] {
            if let selected = attribute(element, key) as? [AXUIElement], selected.count == 1,
               desktopSpotlightMatch(attribute(selected[0], kAXURLAttribute) as? URL, url) { return true }
        }
        if let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
            queue.append(contentsOf: children.prefix(36 - queue.count))
        }
    }
    return false
}

private func searchSpotlight(_ url: URL) throws -> Bool {
    guard desktopClassicSearch(Bundle(path: "/System/Applications/Siri AI.app")?.bundleIdentifier) else { return false }
    let query = desktopSearchName(FileManager.default.displayName(atPath: url.path))
    guard !query.isEmpty, spotlightField() == nil, CGPreflightPostEventAccess() else { return false }
    let shortcut = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")?["64"] as? [String: Any]
    guard desktopSpotlightShortcut(shortcut) else { return false }
    let original = NSWorkspace.shared.frontmostApplication?.processIdentifier
    try spotlightKey("SPACE", flags: .maskCommand) {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == original && spotlightField() == nil
    }
    guard let (pid, field) = try waitForSwitch(0.65, spotlightField) else {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == original || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == spotlightID else { throw DesktopFailure(code: "intervention") }
        return false
    }
    func ownsField() -> Bool {
        guard let (owner, current) = spotlightField() else { return false }
        return owner == pid && CFEqual(current, field)
    }
    func dismiss(_ expected: String) throws {
        var value = expected
        for _ in 0..<2 {
            guard ownsField() else { return }
            try spotlightKey("ESCAPE", pid: pid) { ownsField() && string(field, kAXValueAttribute) == value }
            if try waitForSwitch(0.22, { ownsField() ? nil : true }) == true { return }
            value = ""
        }
        if ownsField() { throw DesktopFailure(code: "focus") }
    }
    try checkSwitch()
    guard ownsField() else { throw DesktopFailure(code: "intervention") }
    let initial = string(field, kAXValueAttribute)
    guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, query as CFString) == .success else {
        try dismiss(initial)
        return false
    }
    let selected = try waitForSwitch(0.65) { () -> Bool? in
        guard ownsField() else { return false }
        guard string(field, kAXValueAttribute) == query else { return nil }
        return selectedApplication(field, url: url) ? true : nil
    }
    guard ownsField(), string(field, kAXValueAttribute) == query else { throw DesktopFailure(code: "intervention") }
    guard selected == true, selectedApplication(field, url: url) else {
        try dismiss(query)
        return false
    }
    try spotlightKey("ENTER", pid: pid) {
        ownsField() && string(field, kAXValueAttribute) == query && selectedApplication(field, url: url)
    }
    if try waitForSwitch(0.35, { ownsField() ? nil : true }) != true {
        try dismiss(query)
        return false
    }
    return true
}

func switchDesktopApplication(_ identifier: String, existing: NSRunningApplication? = nil) throws -> [String: Any] {
    guard !identifier.isEmpty, !blockedApps.contains(identifier), identifier != spotlightID,
          let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
          Bundle(url: url)?.bundleIdentifier == identifier else { throw DesktopFailure(code: "unsupported") }
    func active() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == identifier,
              app.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path else { return nil }
        return app
    }
    frames.removeAll()
    invalidateElements()
    var method = "active"
    if active() == nil {
        if try searchSpotlight(url) {
            method = "spotlight"
        } else {
            try checkSwitch()
            method = "workspace"
            if let existing {
                guard DispatchQueue.main.sync(execute: { existing.activate(options: [.activateIgnoringOtherApps]) }) else { throw DesktopFailure(code: "failed") }
            } else {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            }
        }
    }
    guard let app = try waitForSwitch(4, active) else { throw DesktopFailure(code: "focus") }
    if let existing {
        guard existing.processIdentifier == app.processIdentifier else { throw DesktopFailure(code: "focus") }
        return [:]
    }
    _ = accessibleApp(app.processIdentifier)
    var result: [String: Any] = ["requested": true, "method": method, "processId": app.processIdentifier]
    if let raw = try waitForSwitch(0.35, { try? focusedAttribute(app.processIdentifier, kAXFocusedWindowAttribute) }),
       CFGetTypeID(raw) == AXUIElementGetTypeID() {
        let element = raw as! AXUIElement
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == app.processIdentifier else { throw DesktopFailure(code: "stale") }
        let id = windows.first { $0.value.pid == pid && $0.value.element.map { CFEqual($0, element) } == true }?.key ?? UUID().uuidString
        if windows[id] == nil { windows[id] = WindowRef(pid: pid, element: element) }
        result["windowId"] = id
    }
    guard active()?.processIdentifier == app.processIdentifier else { throw DesktopFailure(code: "focus") }
    return result
}
