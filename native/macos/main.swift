import AppKit
import ApplicationServices
import Foundation
import ImageIO
import UniformTypeIdentifiers

desktopDisclaim(desktopLaunchArguments(CommandLine.arguments), executable: Bundle.main.executablePath ?? CommandLine.arguments[0])

struct DesktopFailure: Error {
    let code: String
}

struct WindowRef {
    let pid: pid_t
    let element: AXUIElement?
    var number: CGWindowID? = nil
    var title: String = ""
}

struct ElementRef {
    let window: String
    let element: AXUIElement
    let role: String
    let name: String
}

var windows: [String: WindowRef] = [:]
var elements: [String: ElementRef] = [:]
var previousElements: [String: ElementRef] = [:]

var batching = false

func invalidateElements() {
    if batching { return }
    if !elements.isEmpty { previousElements = elements }
    elements.removeAll()
}


func feedback(_ point: CGPoint, _ ref: WindowRef, click: Bool = false, fast: Bool = false) throws {
    repeat {
        try waitForUser()
        guard focused(ref) else { throw DesktopFailure(code: "focus") }
        DesktopFeedback.shared.move(point, pid: ref.pid, click: click, fast: fast)
    } while activity.waiting()
    guard !isCancelled() else { throw DesktopFailure(code: "cancelled") }
    guard focused(ref) else { throw DesktopFailure(code: "focus") }
}
struct FrameRef {
    let window: String
    let bounds: CGRect
    let created: Date
    let visual: Bool
}
var frames: [String: FrameRef] = [:]
let frameLifetimeSeconds = 15.0
func rememberFrame(_ window: String, bounds: CGRect, visual: Bool) -> String {
    let id = UUID().uuidString
    frames = [id: FrameRef(window: window, bounds: bounds, created: Date(), visual: visual)]
    return id
}
let cancellation = NSLock()
var cancelled = false
var cancellationGeneration = 0
var heldKeys: Set<CGKeyCode> = []
var heldButtons: Set<Int> = []

func isCancelled() -> Bool {
    cancellation.lock()
    defer { cancellation.unlock() }
    return cancelled
}
func sessionLocked() -> Bool {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
    return (session["CGSSessionScreenIsLocked"] as? Bool) == true || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.loginwindow"
}
func cancelInput() {
    cancellation.lock()
    cancelled = true
    cancellationGeneration += 1
    cancellation.unlock()
}
func beginInput() {
    cancellation.lock()
    cancelled = false
    cancellation.unlock()
}
let blockedApps: Set<String> = ["com.apple.systempreferences", "com.apple.SecurityAgent", "com.apple.loginwindow", "com.apple.Passwords", "com.apple.keychainaccess"]

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

func string(_ element: AXUIElement, _ name: String) -> String {
    (attribute(element, name) as? String) ?? ""
}

func secure(_ element: AXUIElement) -> Bool {
    let role = string(element, kAXRoleAttribute)
    let subrole = string(element, kAXSubroleAttribute)
    return desktopSecure(role, subrole, attribute(element, "AXProtectedContent") as? Bool)
}

func label(_ element: AXUIElement) -> String {
    for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
        let value = string(element, name)
        if !value.isEmpty { return String(value.prefix(160)) }
    }
    return ""
}

let desktopActions = [
    ("press", kAXPressAction), ("show_menu", kAXShowMenuAction),
    ("increment", kAXIncrementAction), ("decrement", kAXDecrementAction),
    ("confirm", kAXConfirmAction), ("scroll_into_view", "AXScrollToVisible")
]
let desktopAttributes = [
    ("focus", kAXFocusedAttribute, true), ("select", kAXSelectedAttribute, true),
    ("expand", kAXExpandedAttribute, true), ("collapse", kAXExpandedAttribute, false)
]

func operations(_ element: AXUIElement, requested: String? = nil, selected: Bool? = nil, expanded: Bool? = nil) -> [String] {
    var names: CFArray?
    var result: [String] = []
    if requested == nil || desktopActions.contains(where: { $0.0 == requested }),
       AXUIElementCopyActionNames(element, &names) == .success, let supported = names as? [String] {
        result = desktopActions.compactMap { supported.contains($0.1) ? $0.0 : nil }
    }
    func writable(_ key: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, key as CFString, &settable) == .success && settable.boolValue
    }
    if (requested == nil || requested == "set_value") && writable(kAXValueAttribute) { result.append("set_value") }
    for (operation, key, desired) in desktopAttributes where requested == nil || requested == operation {
        if key == kAXExpandedAttribute {
            let state = expanded ?? (requested == nil ? nil : attribute(element, key) as? Bool)
            guard state == !desired else { continue }
        }
        if key == kAXSelectedAttribute {
            let state = selected ?? (requested == nil ? nil : attribute(element, key) as? Bool)
            guard state == false else { continue }
        }
        if writable(key) { result.append(operation) }
    }
    return result
}

func desktopText(_ raw: AnyObject?) -> String {
    if let string = raw as? String { return string }
    if let number = raw as? NSNumber { return number.stringValue }
    if let attributed = raw as? NSAttributedString { return attributed.string }
    return ""
}

func appAllowed(_ pid: pid_t) -> Bool {
    guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
    return !blockedApps.contains(app.bundleIdentifier ?? "")
}

func focusedAttribute(_ pid: pid_t, _ name: String) throws -> AnyObject? {
    let app = AXUIElementCreateApplication(pid)
    var value: CFTypeRef?
    for timeout: Float in [0.05, 0.2] {
        AXUIElementSetMessagingTimeout(app, timeout)
        switch AXUIElementCopyAttributeValue(app, name as CFString, &value) {
        case .success: return value
        case .noValue, .attributeUnsupported: return nil
        case .cannotComplete: continue
        default: throw DesktopFailure(code: "focus")
        }
    }
    throw DesktopFailure(code: "focus")
}

func accessibleApp(_ pid: pid_t) -> AXUIElement {
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.25)
    AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    return root
}

func windowTitle(_ ref: WindowRef) -> String {
    let title = ref.element.map { string($0, kAXTitleAttribute) } ?? ""
    return title.isEmpty ? ref.title : title
}
func isModalWindow(_ ref: WindowRef) -> Bool {
    guard let element = ref.element else { return false }
    return string(element, kAXRoleAttribute) == "AXSheet" || (attribute(element, "AXModal") as? Bool) == true
}
let desktopTraversalDepth = 24
let metadataAttributes = [kAXRoleAttribute, kAXSubroleAttribute, "AXProtectedContent", kAXChildrenAttribute] as CFArray

func traversalNode(_ element: AXUIElement) -> (role: String, children: [AXUIElement]?)? {
    let values = attributeValues(element, metadataAttributes)
    let role = values[0] as? String ?? ""
    guard !desktopSecure(role, values[1] as? String ?? "", values[2] as? Bool) else { return nil }
    return (role, values[3] as? [AXUIElement])
}

func windowMetadata(_ ref: WindowRef) -> [String: Any] {
    var result: [String: Any] = ["title": windowTitle(ref), "application": NSRunningApplication(processIdentifier: ref.pid)?.bundleIdentifier ?? "", "accessibility": ref.element != nil, "modal": isModalWindow(ref), "active": focused(ref)]
    guard let element = ref.element else { return result }
    var queue = [(element, 0)]
    var visited = 0
    let started = Date()
    while visited < queue.count && visited < 200 && Date().timeIntervalSince(started) < 1 {
        let (element, depth) = queue[visited]
        visited += 1
        guard let node = traversalNode(element) else { continue }
        if node.role == "AXWebArea" {
            result["documentTitle"] = label(element)
            if let url = attribute(element, kAXURLAttribute) as? URL { result["documentUrl"] = String(url.absoluteString.prefix(2000)) }
            else if let url = attribute(element, kAXURLAttribute) as? String { result["documentUrl"] = String(url.prefix(2000)) }
            break
        }
        if depth < desktopTraversalDepth, let children = node.children {
            queue.append(contentsOf: children.prefix(100).map { ($0, depth + 1) })
        }
    }
    return result
}

func listWindows(_ application: String?) -> [String: Any] {
    beginInput()
    windows.removeAll()
    frames.removeAll()
    elements.removeAll()
    previousElements.removeAll()
    var result: [[String: Any]] = []
    let graphics = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && appAllowed(app.processIdentifier) && (application == nil || app.bundleIdentifier == application || String(app.processIdentifier) == application) {
        let root = accessibleApp(app.processIdentifier)
        var children = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
        if let focused = attribute(root, kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() {
            let element = focused as! AXUIElement
            var owner: pid_t = 0
            if AXUIElementGetPid(element, &owner) == .success && owner == app.processIdentifier && !children.contains(where: { CFEqual($0, element) }) { children.insert(element, at: 0) }
        }
        let native = graphics.filter { $0[kCGWindowOwnerPID as String] as? Int == Int(app.processIdentifier) && $0[kCGWindowLayer as String] as? Int == 0 }
        var discovered: [WindowRef] = []
        for entry in native.prefix(20) {
            guard let number = entry[kCGWindowNumber as String] as? CGWindowID, let raw = entry[kCGWindowBounds as String] as? NSDictionary, let box = CGRect(dictionaryRepresentation: raw), box.width > 1, box.height > 1 else { continue }
            let child = children.first { element in
                guard let rect = try? bounds(WindowRef(pid: app.processIdentifier, element: element)) else { return false }
                return desktopSameWindow(rect, box)
            }
            discovered.append(WindowRef(pid: app.processIdentifier, element: child, number: number, title: entry[kCGWindowName as String] as? String ?? ""))
        }
        if discovered.isEmpty { discovered = children.prefix(20).map { WindowRef(pid: app.processIdentifier, element: $0) } }
        for ref in discovered {
            let id = UUID().uuidString
            windows[id] = ref
            result.append(["windowId": id, "processId": app.processIdentifier, "app": app.localizedName ?? "", "title": String(windowTitle(ref).prefix(160)), "accessibility": ref.element != nil, "active": focused(ref), "modal": isModalWindow(ref)])
            if result.count >= 100 { return ["windows": result, "truncated": true] }
        }
    }
    return ["windows": result, "truncated": false]
}

func window(_ id: String) throws -> WindowRef {
    guard let ref = windows[id], appAllowed(ref.pid) else { throw DesktopFailure(code: "stale") }
    if let element = ref.element { guard !string(element, kAXRoleAttribute).isEmpty else { throw DesktopFailure(code: "stale") } }
    else { _ = try bounds(ref) }
    return ref
}

let snapshotAttributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute, kAXEnabledAttribute, kAXChildrenAttribute, "AXProtectedContent",
    kAXIdentifierAttribute, kAXPlaceholderValueAttribute, kAXFocusedAttribute, kAXSelectedAttribute, kAXExpandedAttribute,
    kAXRoleDescriptionAttribute, kAXValueDescriptionAttribute, kAXMenuItemCmdCharAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray

func attributeValues(_ element: AXUIElement, _ attributes: CFArray) -> [AnyObject?] {
    var raw: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(element, attributes, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success, let values = raw as [AnyObject]?, values.count == CFArrayGetCount(attributes) else {
        return (attributes as! [String]).map { attribute(element, $0) }
    }
    return values.map { value in CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetType(value as! AXValue) == .axError ? nil : value }
}

struct ElementIndex {
    private var buckets: [CFHashCode: [(AXUIElement, String)]] = [:]
    mutating func insert(_ element: AXUIElement, _ key: String = "") -> Bool {
        let hash = CFHash(element)
        if buckets[hash]?.contains(where: { CFEqual($0.0, element) }) == true { return false }
        buckets[hash, default: []].append((element, key))
        return true
    }
    func key(_ element: AXUIElement) -> String? { buckets[CFHash(element)]?.first(where: { CFEqual($0.0, element) })?.1 }
}

func applicationMenuItems(_ ref: WindowRef, all: Bool) -> [AXUIElement] {
    guard focused(ref), !isModalWindow(ref) else { return [] }
    let root = AXUIElementCreateApplication(ref.pid)
    AXUIElementSetMessagingTimeout(root, 0.2)
    guard let raw = attribute(root, kAXMenuBarAttribute),
          CFGetTypeID(raw) == AXUIElementGetTypeID(),
          let entries = attribute(raw as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
          !entries.isEmpty else { return [] }
    if all { return Array(entries.dropFirst().prefix(40)) }
    guard let application = entries.dropFirst().first,
          let menus = attribute(application, kAXChildrenAttribute) as? [AXUIElement],
          let menu = menus.first, let items = attribute(menu, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
    return items.prefix(16).filter { item in
        var owner: pid_t = 0
        return AXUIElementGetPid(item, &owner) == .success && owner == ref.pid && string(item, kAXRoleAttribute) == kAXMenuItemRole
    }
}

func snapshot(_ id: String, request: [String: Any] = [:]) throws -> [String: Any] {
    let scope = request["scope"] as? String ?? "window"
    let offset = request["offset"] as? Int ?? 0
    let limit = request["limit"] as? Int ?? 100
    guard ["window", "menus", "focused"].contains(scope), (0...10000).contains(offset), (1...100).contains(limit) else { throw DesktopFailure(code: "unsupported") }
    var ref = try window(id)
    let frame = try bounds(ref)
    if ref.element == nil && focused(ref) {
        let app = accessibleApp(ref.pid)
        if let raw = attribute(app, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let element = raw as! AXUIElement
            let candidate = WindowRef(pid: ref.pid, element: element)
            var owner: pid_t = 0
            if AXUIElementGetPid(element, &owner) == .success, owner == ref.pid,
               let rect = try? bounds(candidate), desktopSameWindow(rect, frame) {
                ref = WindowRef(pid: ref.pid, element: element, number: ref.number, title: ref.title)
                windows[id] = ref
            }
        }
    }
    let inputFrameId = rememberFrame(id, bounds: frame, visual: false)
    var roots: [AXUIElement] = []
    if scope == "focused" {
        guard focused(ref), let window = ref.element,
              let raw = try focusedAttribute(ref.pid, kAXFocusedUIElementAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { throw DesktopFailure(code: "focus") }
        let current = raw as! AXUIElement
        guard CFEqual(current, window) || attribute(current, kAXWindowAttribute).map({ CFEqual($0, window) }) == true else { throw DesktopFailure(code: "focus") }
        roots = [current]
    } else {
        if scope == "window", let element = ref.element { roots.append(element) }
        roots.append(contentsOf: applicationMenuItems(ref, all: scope == "menus"))
    }
    var known = ElementIndex()
    for (uid, item) in elements.isEmpty ? previousElements : elements where item.window == id { _ = known.insert(item.element, uid) }
    var queue: [(AXUIElement, Int, String?)] = roots.map { ($0, 0, nil) }
    var skipped = 0
    let budget = 1600
    var head = 0
    var nodes: [[String: Any]] = []
    var visited = ElementIndex()
    var visitedCount = 0
    var retained: [String: ElementRef] = [:]
    let start = Date()
    var truncated = false
    while head < queue.count {
        if isCancelled() { throw DesktopFailure(code: "cancelled") }
        if visitedCount >= budget || nodes.count >= limit || Date().timeIntervalSince(start) > 3 { truncated = true; break }
        let (element, depth, parent) = queue[head]
        head += 1
        guard visited.insert(element) else { continue }
        visitedCount += 1
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success && owner == ref.pid else { continue }
        let values = attributeValues(element, snapshotAttributes)
        let text = { (index: Int) in (values[index] as? String) ?? "" }
        let role = text(0)
        if desktopSecure(role, text(1), values[8] as? Bool) { continue }
        let name = [2, 3, 4].map(text).first(where: { !$0.isEmpty }).map { String($0.prefix(160)) } ?? ""
        let value = desktopText(values[5])
        let selected = values[12] as? Bool
        let expanded = values[13] as? Bool
        let actions = role.isEmpty ? [] : operations(element, selected: selected, expanded: expanded)
        var nextParent = parent
        if !role.isEmpty && (!name.isEmpty || !actions.isEmpty || !value.isEmpty || !text(10).isEmpty || selected != nil || expanded != nil || role == kAXStaticTextRole || role == kAXTextAreaRole || role == "AXWebArea" || role == "AXTable" || role == "AXRow") {
            if skipped < offset {
                skipped += 1
            } else {
                let uid = known.key(element) ?? UUID().uuidString
                nextParent = uid
                retained[uid] = ElementRef(window: id, element: element, role: role, name: name)
                var node: [String: Any] = ["uid": uid, "role": role, "name": name, "enabled": (values[6] as? Bool) ?? true, "operations": actions]
                node["parentUid"] = parent
                if !actions.isEmpty, let box = try? desktopRect(values[17], values[18]), frame.intersects(box) {
                    node["bounds"] = ["x": (box.minX - frame.minX).rounded(), "y": (box.minY - frame.minY).rounded(), "width": box.width.rounded(), "height": box.height.rounded()]
                }
                if !value.isEmpty { node["value"] = String(value.prefix(240)) }
                for (key, index) in [("subrole", 1), ("description", 3), ("help", 4), ("identifier", 9), ("placeholder", 10), ("roleDescription", 14), ("valueDescription", 15), ("shortcut", 16)] {
                    let detail = String(text(index).prefix(160))
                    if !detail.isEmpty && detail != name { node[key] = detail }
                }
                node["focused"] = values[11] as? Bool
                node["selected"] = selected
                node["expanded"] = expanded
                nodes.append(node)
            }
        }
        if role == kAXMenuItemRole && scope != "menus" { continue }
        var children = values[7] as? [AXUIElement] ?? []
        if children.isEmpty {
            for key in desktopChildAttributes(role) {
                if let extra = attribute(element, key) as? [AXUIElement], !extra.isEmpty { children = extra; break }
            }
        }
        guard !children.isEmpty else { continue }
        if depth >= desktopTraversalDepth { truncated = true; continue }
        let remaining = max(0, budget - queue.count)
        if children.count > remaining { truncated = true }
        queue.append(contentsOf: children.prefix(remaining).map { ($0, depth + 1, nextParent) })
    }
    elements = retained
    previousElements = retained
    var result: [String: Any] = ["windowId": id, "nodes": nodes, "truncated": truncated, "inputFrameId": inputFrameId, "scope": scope, "accessibility": !roots.isEmpty]
    if let application = NSRunningApplication(processIdentifier: ref.pid)?.bundleIdentifier { result["application"] = application }
    if nodes.count == limit && head < queue.count { result["nextOffset"] = offset + nodes.count }
    return result
}

final class SettleClock {
    var lastChange: Double = 0
    let log = DesktopChangeLog()
}

let settleNotifications = [kAXValueChangedNotification, kAXFocusedUIElementChangedNotification, kAXLayoutChangedNotification, kAXCreatedNotification, kAXUIElementDestroyedNotification, kAXSelectedTextChangedNotification, kAXTitleChangedNotification, kAXWindowCreatedNotification, kAXMenuOpenedNotification, kAXFocusedWindowChangedNotification, kAXSelectedChildrenChangedNotification, "AXElementBusyChanged"]

func observingChanges<T>(_ pid: pid_t, _ body: (SettleClock) -> T) -> T {
    let clock = SettleClock()
    var observer: AXObserver?
    let callback: AXObserverCallback = { _, element, notification, context in
        guard let context else { return }
        let clock = Unmanaged<SettleClock>.fromOpaque(context).takeUnretainedValue()
        let now = ProcessInfo.processInfo.systemUptime
        if clock.log.counts(String(CFHash(element)), notification: notification as String, at: now) { clock.lastChange = now }
    }
    guard AXObserverCreate(pid, callback, &observer) == .success, let observer else {
        return body(clock)
    }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.1)
    let context = Unmanaged.passUnretained(clock).toOpaque()
    let registered = settleNotifications.filter { AXObserverAddNotification(observer, app, $0 as CFString, context) == .success }
    let source = AXObserverGetRunLoopSource(observer)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
    defer {
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode)
        for name in registered { AXObserverRemoveNotification(observer, app, name as CFString) }
    }
    return withExtendedLifetime(clock) { body(clock) }
}

func awaitChange(_ seconds: Double) {
    if CFRunLoopRunInMode(.defaultMode, seconds, true) == .finished { Thread.sleep(forTimeInterval: seconds) }
}

func waitForSettle(_ clock: SettleClock) -> Int {
    let started = ProcessInfo.processInfo.systemUptime
    while !isCancelled() && !desktopSettled(started: started, lastChange: clock.lastChange, now: ProcessInfo.processInfo.systemUptime) {
        awaitChange(0.01)
    }
    return Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
}

func waitForSettle(_ pid: pid_t) -> Int {
    observingChanges(pid) { waitForSettle($0) }
}

func refetch(_ ref: WindowRef, role: String, name: String) -> AXUIElement? {
    guard let root = ref.element, !role.isEmpty else { return nil }
    var queue = [(root, 0)]
    var head = 0
    var matches: [AXUIElement] = []
    var visited = ElementIndex()
    let start = Date()
    while head < queue.count && head < 600 && matches.count < 2 && Date().timeIntervalSince(start) < 1 {
        let (element, depth) = queue[head]
        head += 1
        guard visited.insert(element), let node = traversalNode(element) else { continue }
        if node.role == role && label(element) == name { matches.append(element) }
        if depth < desktopTraversalDepth, let children = node.children {
            queue.append(contentsOf: children.prefix(100).map { ($0, depth + 1) })
        }
    }
    return desktopUniqueMatch(matches)
}

func target(_ request: [String: Any]) throws -> (WindowRef, ElementRef) {
    let id = request["windowId"] as? String ?? ""
    let ref = try window(id)
    let uid = request["uid"] as? String ?? ""
    guard var item = elements[uid], item.window == id else { throw DesktopFailure(code: "stale") }
    if string(item.element, kAXRoleAttribute) != item.role || label(item.element) != item.name {
        guard item.role != kAXMenuItemRole, !item.name.isEmpty, let element = refetch(ref, role: item.role, name: item.name) else { throw DesktopFailure(code: "stale") }
        item = ElementRef(window: id, element: element, role: item.role, name: item.name)
        elements[uid] = item
    }
    guard !secure(item.element) else { throw DesktopFailure(code: "secure") }
    var pid: pid_t = 0
    guard AXUIElementGetPid(item.element, &pid) == .success && pid == ref.pid else { throw DesktopFailure(code: "stale") }
    return (ref, item)
}

let readinessAttributes = [kAXEnabledAttribute, "AXElementBusy"] as CFArray

func requireReady(_ element: AXUIElement) throws {
    let flags = attributeValues(element, readinessAttributes)
    guard desktopReady(enabled: flags[0] as? Bool, busy: flags[1] as? Bool) else { throw DesktopFailure(code: "stale") }
}

func readyTarget(_ request: [String: Any], operation: String, afterMutation: Bool) throws -> (WindowRef, ElementRef) {
    let deadline = ProcessInfo.processInfo.systemUptime + (afterMutation ? 0.8 : 0)
    guard let uid = request["uid"] as? String, elements[uid]?.window == request["windowId"] as? String else { throw DesktopFailure(code: "stale") }
    while true {
        try waitForUser()
        do {
            let (ref, item) = try target(request)
            guard focused(ref) else { throw DesktopFailure(code: "focus") }
            try requireReady(item.element)
            guard operations(item.element, requested: operation).contains(operation) else { throw DesktopFailure(code: "unsupported") }
            return (ref, item)
        } catch let error as DesktopFailure {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard error.code == "stale", remaining > 0 else { throw error }
            awaitChange(min(remaining, 0.04))
        }
    }
}

func act(_ request: [String: Any], afterMutation: Bool = false) throws -> [String: Any] {
    let operation = request["operation"] as? String ?? ""
    let (ref, item) = try readyTarget(request, operation: operation, afterMutation: afterMutation)
    if item.role != kAXMenuItemRole, let rect = try? bounds(WindowRef(pid: ref.pid, element: item.element)) {
        try feedback(CGPoint(x: rect.midX, y: rect.midY), ref, click: operation == "press", fast: request["pace"] as? String == "fast")
    }
    try waitForUser()
    let (_, current) = try target(request)
    guard CFEqual(item.element, current.element) else { throw DesktopFailure(code: "stale") }
    try requireReady(current.element)
    guard focused(ref) else { throw DesktopFailure(code: "focus") }
    var result: AXError = .success
    guard operations(item.element, requested: operation).contains(operation) else { throw DesktopFailure(code: "unsupported") }
    if let (_, action) = desktopActions.first(where: { $0.0 == operation }) {
        result = AXUIElementPerformAction(item.element, action as CFString)
    } else if let (_, key, state) = desktopAttributes.first(where: { $0.0 == operation }) {
        result = AXUIElementSetAttributeValue(item.element, key as CFString, state ? kCFBooleanTrue : kCFBooleanFalse)
    } else if operation == "set_value" {
        guard let value = request["value"] as? String, value.count <= 8000 else { throw DesktopFailure(code: "unsupported") }
        guard !isCancelled(), focused(ref) else { throw DesktopFailure(code: "focus") }
        result = AXUIElementSetAttributeValue(item.element, kAXValueAttribute as CFString, value as CFString)
        guard result == .success else { throw DesktopFailure(code: "failed") }
        invalidateElements()
        if !batching { frames.removeAll() }
        return ["performed": operation, "verified": string(item.element, kAXValueAttribute) == value]
    } else { throw DesktopFailure(code: "unsupported") }
    guard result == .success else { throw DesktopFailure(code: "failed") }
    invalidateElements()
    if !batching { frames.removeAll() }
    return ["performed": operation, "verified": false]
}


let geometryAttributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray

func bounds(_ ref: WindowRef) throws -> CGRect {
    if let number = ref.number {
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]] ?? []
        guard let entry = info.first, entry[kCGWindowOwnerPID as String] as? Int == Int(ref.pid), let raw = entry[kCGWindowBounds as String] as? NSDictionary, let box = CGRect(dictionaryRepresentation: raw), box.width > 0, box.height > 0 else { throw DesktopFailure(code: "stale") }
        return box
    }
    guard let element = ref.element else { throw DesktopFailure(code: "stale") }
    let geometry = attributeValues(element, geometryAttributes)
    return try desktopRect(geometry[0], geometry[1])
}

func desktopRect(_ position: AnyObject?, _ size: AnyObject?) throws -> CGRect {
    guard let position, let size else { throw DesktopFailure(code: "stale") }
    var point = CGPoint.zero
    var dimensions = CGSize.zero
    guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(), AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &dimensions), point.x.isFinite, point.y.isFinite, dimensions.width.isFinite, dimensions.height.isFinite, dimensions.width > 0, dimensions.height > 0 else { throw DesktopFailure(code: "stale") }
    return CGRect(origin: point, size: dimensions)
}

func screenshot(_ request: [String: Any]) throws -> [String: Any] {
    guard CGPreflightScreenCaptureAccess() else { throw DesktopFailure(code: "screen_permission") }
    let id = request["windowId"] as? String ?? ""
    let ref = try window(id)
    let rect = try bounds(ref)
    let info = ref.number == nil ? CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] : []
    guard let number = ref.number ?? info.first(where: { entry in
        guard entry[kCGWindowOwnerPID as String] as? Int == Int(ref.pid), let raw = entry[kCGWindowBounds as String] as? NSDictionary, let box = CGRect(dictionaryRepresentation: raw) else { return false }
        return abs(box.origin.x - rect.origin.x) < 2 && abs(box.origin.y - rect.origin.y) < 2 && abs(box.width - rect.width) < 2 && abs(box.height - rect.height) < 2
    })?[kCGWindowNumber as String] as? UInt32 else { throw DesktopFailure(code: "stale") }
    let size = captureSize(rect.size, scale: NSScreen.screens.first(where: { $0.frame.intersects(rect) })?.backingScaleFactor ?? 2, limit: 1280)
    guard let image = captureWindow(number, size: size) else { throw DesktopFailure(code: "stale") }
    let width = image.width
    let height = image.height
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw DesktopFailure(code: "failed") }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
    guard CGImageDestinationFinalize(destination), data.length < 4000000 else { throw DesktopFailure(code: "failed") }
    let frameId = rememberFrame(id, bounds: rect, visual: true)
    return ["frameId": frameId, "windowId": id, "width": width, "height": height, "coordinateWidth": rect.width, "coordinateHeight": rect.height, "imageScale": rect.width > 0 ? Double(width) / Double(rect.width) : 1.0, "frameTtlMs": Int(frameLifetimeSeconds * 1000), "images": [["data": data.base64EncodedString(), "mimeType": "image/jpeg"]]]
}

let keyCodes: [String: CGKeyCode] = ["A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13, "E": 14, "R": 15, "Y": 16, "T": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "O": 31, "U": 32, "I": 34, "P": 35, "L": 37, "J": 38, "K": 40, "N": 45, "M": 46, "ENTER": 36, "TAB": 48, "SPACE": 49, "COMMA": 43, "BACKSPACE": 51, "ESCAPE": 53, "META": 55, "SHIFT": 56, "ALT": 58, "CTRL": 59, "LEFT": 123, "RIGHT": 124, "DOWN": 125, "UP": 126]

func keyEvent(_ code: CGKeyCode, _ down: Bool) {
    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }
    event.flags = desktopModifierFlags(heldKeys)
    if desktopModifierCodes[code] != nil { event.type = .flagsChanged }
    event.postDesktopEvent()
}
func mouseEvent(_ button: Int, _ down: Bool, _ point: CGPoint) {
    let type: CGEventType = button == 0 ? (down ? .leftMouseDown : .leftMouseUp) : button == 1 ? (down ? .rightMouseDown : .rightMouseUp) : (down ? .otherMouseDown : .otherMouseUp)
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: CGMouseButton(rawValue: UInt32(button))!)?.postDesktopEvent()
}
func releaseInput() {
    let codes = heldKeys.sorted { left, right in
        let leftModifier = desktopModifierCodes[left] != nil
        let rightModifier = desktopModifierCodes[right] != nil
        return leftModifier == rightModifier ? left < right : !leftModifier
    }
    for code in codes { heldKeys.remove(code); keyEvent(code, false) }
    let point = CGEvent(source: nil)?.location ?? .zero
    for button in heldButtons { mouseEvent(button, false, point) }
    heldKeys.removeAll()
    heldButtons.removeAll()
}
let activity = DesktopActivity()

@discardableResult
func waitForUser() throws -> Bool {
    let paused = try activity.waitUntilIdle(check: {
        guard !isCancelled() else { throw DesktopFailure(code: "cancelled") }
    }, release: releaseInput) {
        FileHandle.standardError.write(Data("arara-desktop:waiting-for-user\n".utf8))
    }
    if paused && sessionLocked() { throw DesktopFailure(code: "session_locked") }
    return paused
}

func checkedFrame(_ request: [String: Any]) throws -> (WindowRef, FrameRef) {
    let ref = try window(request["windowId"] as? String ?? "")
    guard let frame = frames[request["frameId"] as? String ?? ""], frame.window == request["windowId"] as? String, Date().timeIntervalSince(frame.created) < frameLifetimeSeconds, try bounds(ref) == frame.bounds else { throw DesktopFailure(code: "stale") }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == ref.pid else { throw DesktopFailure(code: "focus") }
    guard focused(ref) else { throw DesktopFailure(code: "focus") }
    if let focusedElement = try focusedAttribute(ref.pid, kAXFocusedUIElementAttribute), CFGetTypeID(focusedElement) == AXUIElementGetTypeID(), secure(focusedElement as! AXUIElement) { throw DesktopFailure(code: "secure") }
    return (ref, frame)
}
func focused(_ ref: WindowRef) -> Bool {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    guard front == ref.pid else { return false }
    if let number = ref.number, ref.element == nil {
        let graphics = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return graphics.first { $0[kCGWindowOwnerPID as String] as? Int == Int(ref.pid) && $0[kCGWindowLayer as String] as? Int == 0 }?[kCGWindowNumber as String] as? CGWindowID == number
    }
    guard let current = try? focusedAttribute(ref.pid, kAXFocusedWindowAttribute) else { return false }
    return ref.element.map { CFEqual(current, $0) } ?? false
}
func input(_ request: [String: Any]) throws -> [String: Any] {
    try waitForUser()
    let (ref, frame) = try checkedFrame(request)
    let operation = request["operation"] as? String ?? ""
    guard frame.visual || ["keys", "text"].contains(operation) && (request["dx"] as? Int ?? 0) == 0 && (request["dy"] as? Int ?? 0) == 0 else { throw DesktopFailure(code: "visual_frame_required") }
    let duration = request["durationMs"] as? Int ?? 0
    guard duration >= 0 && duration <= 5000 else { throw DesktopFailure(code: "unsupported") }
    guard !isCancelled() else { throw DesktopFailure(code: "cancelled") }
    defer { releaseInput(); if !batching { frames.removeAll() }; invalidateElements() }
    if operation == "move" || operation == "click" {
        guard let x = request["x"] as? Double, let y = request["y"] as? Double, x.isFinite, y.isFinite, x >= 0, y >= 0, x < frame.bounds.width, y < frame.bounds.height else { throw DesktopFailure(code: "unsupported") }
        let point = CGPoint(x: frame.bounds.minX + x, y: frame.bounds.minY + y)
        try feedback(point, ref, click: operation == "click", fast: request["pace"] as? String == "fast")
        _ = try checkedFrame(request)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.postDesktopEvent()
        if operation == "click" {
            let button = request["button"] as? String ?? "left"
            guard ["left", "right", "middle"].contains(button) else { throw DesktopFailure(code: "unsupported") }
            let code = button == "left" ? 0 : button == "right" ? 1 : 2
            heldButtons.insert(code)
            mouseEvent(code, true, point)
        }
    } else if operation == "scroll" {
        let dx = request["dx"] as? Int ?? 0
        let dy = request["dy"] as? Int ?? 0
        guard abs(dx) <= 2000 && abs(dy) <= 2000, dx != 0 || dy != 0 else { throw DesktopFailure(code: "unsupported") }
        let point = CGPoint(x: frame.bounds.midX, y: frame.bounds.midY)
        try feedback(point, ref)
        _ = try checkedFrame(request)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.postDesktopEvent()
        let deltas = desktopScrollDeltas(dx, dy, reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        for (index, delta) in deltas.enumerated() {
            if index > 0 { Thread.sleep(forTimeInterval: 0.008) }
            if try waitForUser() {
                _ = try checkedFrame(request)
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.postDesktopEvent()
            }
            guard !isCancelled(), focused(ref), try bounds(ref) == frame.bounds else { throw DesktopFailure(code: "focus") }
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(-delta.1), wheel2: Int32(-delta.0), wheel3: 0)?.postDesktopEvent()
        }
    } else if operation == "relative_move" {
        let dx = request["dx"] as? Int ?? 0
        let dy = request["dy"] as? Int ?? 0
        guard abs(dx) <= 2000 && abs(dy) <= 2000 else { throw DesktopFailure(code: "unsupported") }
        let current = CGEvent(source: nil)?.location ?? frame.bounds.origin
        let point = CGPoint(x: min(max(current.x + Double(dx), frame.bounds.minX), frame.bounds.maxX - 1), y: min(max(current.y + Double(dy), frame.bounds.minY), frame.bounds.maxY - 1))
        try feedback(point, ref)
        guard let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else { throw DesktopFailure(code: "failed") }
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        event.postDesktopEvent()
    } else if operation == "keys" {
        guard let keys = request["keys"] as? [String], !keys.isEmpty, keys.count <= 6 else { throw DesktopFailure(code: "unsupported") }
        guard !desktopModifierCodes.keys.contains(where: { CGEventSource.keyState(.combinedSessionState, key: $0) }) else { throw DesktopFailure(code: "intervention") }
        let codes = try keys.map { key -> CGKeyCode in
            guard let code = keyCodes[key.uppercased()] else { throw DesktopFailure(code: "unsupported") }
            guard !CGEventSource.keyState(.combinedSessionState, key: code) else { throw DesktopFailure(code: "intervention") }
            return code
        }
        for code in codes { heldKeys.insert(code); keyEvent(code, true) }
    } else if operation == "text" {
        guard let text = request["value"] as? String, text.utf16.count <= 8000 else { throw DesktopFailure(code: "unsupported") }
        let field = try focusedAttribute(ref.pid, kAXFocusedUIElementAttribute)
        for part in desktopTextSlices(text) {
            if try waitForUser() {
                _ = try checkedFrame(request)
                guard let field, let current = try focusedAttribute(ref.pid, kAXFocusedUIElementAttribute), CFEqual(field, current) else { throw DesktopFailure(code: "focus") }
            }
            guard !isCancelled(), focused(ref) else { throw DesktopFailure(code: "focus") }
            let values = Array(part.utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { throw DesktopFailure(code: "failed") }
                values.withUnsafeBufferPointer { buffer in event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress) }
                event.postDesktopEvent()
            }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { Thread.sleep(forTimeInterval: 0.008) }
        }
    } else { throw DesktopFailure(code: "unsupported") }
    let cameraX = operation == "keys" ? request["dx"] as? Int ?? 0 : 0
    let cameraY = operation == "keys" ? request["dy"] as? Int ?? 0 : 0
    guard abs(cameraX) <= 2000 && abs(cameraY) <= 2000 else { throw DesktopFailure(code: "unsupported") }
    let started = Date()
    let deadline = started.addingTimeInterval(Double(duration) / 1000)
    var movedX = 0
    var movedY = 0
    while Date() < deadline {
        if try waitForUser() { break }
        guard focused(ref), try bounds(ref) == frame.bounds else { throw DesktopFailure(code: "focus") }
        if cameraX != 0 || cameraY != 0 {
            let progress = min(1.0, Date().timeIntervalSince(started) / max(0.001, Double(duration) / 1000))
            let nextX = Int(Double(cameraX) * progress)
            let nextY = Int(Double(cameraY) * progress)
            let current = CGEvent(source: nil)?.location ?? frame.bounds.origin
            let point = CGPoint(x: min(max(current.x + Double(nextX - movedX), frame.bounds.minX), frame.bounds.maxX - 1), y: min(max(current.y + Double(nextY - movedY), frame.bounds.minY), frame.bounds.maxY - 1))
            if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) {
                move.setIntegerValueField(.mouseEventDeltaX, value: Int64(nextX - movedX))
                move.setIntegerValueField(.mouseEventDeltaY, value: Int64(nextY - movedY))
                move.postDesktopEvent()
            }
            movedX = nextX; movedY = nextY
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return ["performed": operation, "released": true, "verified": false]
}

func batch(_ request: [String: Any]) throws -> [String: Any] {
    guard let steps = request["steps"] as? [[String: Any]], !steps.isEmpty, steps.count <= 20 else { throw DesktopFailure(code: "unsupported") }
    let windowId = request["windowId"] as? String ?? ""
    let observe = zip(steps, steps.dropFirst()).contains { previous, next in
        next["action"] as? String == "act" || (next["action"] as? String == "input" && desktopNeedsSettle(previous: previous["operation"] as? String, next: next["operation"] as? String))
    }
    if observe, let ref = windows[windowId], appAllowed(ref.pid) {
        return observingChanges(ref.pid) { runBatch(steps, windowId, $0) }
    }
    return runBatch(steps, windowId, nil)
}

func runBatch(_ steps: [[String: Any]], _ windowId: String, _ clock: SettleClock?) -> [String: Any] {
    batching = true
    defer { batching = false; frames.removeAll(); invalidateElements() }
    var results: [[String: Any]] = []
    for (index, raw) in steps.enumerated() {
        var step = raw
        step["windowId"] = windowId
        let action = step["action"] as? String ?? ""
        do {
            try waitForUser()
            switch action {
            case "act": results.append(try act(step, afterMutation: index > 0))
            case "input":
                if index > 0, let clock, desktopNeedsSettle(previous: steps[index - 1]["operation"] as? String, next: step["operation"] as? String) {
                    results[index - 1]["settledMs"] = waitForSettle(clock)
                    guard !isCancelled() else { throw DesktopFailure(code: "cancelled") }
                }
                results.append(try input(step))
            case "wait":
                let duration = step["durationMs"] as? Int ?? 0
                guard duration >= 0 && duration <= 2000 else { throw DesktopFailure(code: "unsupported") }
                let deadline = Date().addingTimeInterval(Double(duration) / 1000)
                while Date() < deadline {
                    try waitForUser()
                    Thread.sleep(forTimeInterval: 0.01)
                }
                results.append(["waited": duration])
            default: throw DesktopFailure(code: "unsupported")
            }
        } catch {
            return ["completed": index, "results": results, "failedStep": index, "error": (error as? DesktopFailure)?.code ?? "failed", "verified": false]
        }
    }
    return ["completed": steps.count, "results": results, "verified": false]
}

func execute(_ request: [String: Any]) throws -> [String: Any] {
    guard request["version"] as? Int == 1 else { throw DesktopFailure(code: "unsupported") }
    let action = request["action"] as? String ?? ""
    if action == "status" {
        let locked = sessionLocked()
        var status: [String: Any] = ["appVersion": appVersion, "platform": "darwin", "accessibility": AXIsProcessTrusted(), "actions": ["list_windows", "focus_window", "take_snapshot", "read", "act", "take_screenshot", "input", "batch", "launch_app", "stop"], "screenshots": CGPreflightScreenCaptureAccess(), "input": AXIsProcessTrusted() && !locked, "sessionLocked": locked, "audio": false, "responsible": desktopResponsibility()]
        if let url = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!), let identifier = Bundle(url: url)?.bundleIdentifier { status["defaultBrowser"] = identifier }
        return status
    }
    if action == "stop" { releaseInput(); frames.removeAll(); ControlNotice.shared.hide(wait: true); DesktopFeedback.shared.stop(); return ["stopped": true] }
    let controlling = ["input", "act", "batch", "focus_window", "launch_app"].contains(action)
    if controlling && sessionLocked() { throw DesktopFailure(code: "session_locked") }
    guard AXIsProcessTrusted() else { throw DesktopFailure(code: "permission") }
    ControlNotice.shared.beginUse()
    defer { ControlNotice.shared.endUse { DesktopFeedback.shared.hide() } }
    let activityTitle = request["activityTitle"] as? String
    if controlling || activityTitle != nil && ["list_windows", "window_info", "take_snapshot", "read", "take_screenshot"].contains(action) {
        ControlNotice.shared.show(activityTitle: activityTitle)
    }
    if controlling { try waitForUser() }
    switch action {
    case "window_info":
        let ref = try window(request["windowId"] as? String ?? "")
        return windowMetadata(ref)
    case "take_screenshot": return try screenshot(request)
    case "input":
        var reply = try input(request)
        if (request["operation"] as? String) != "move", let ref = windows[request["windowId"] as? String ?? ""] { reply["settledMs"] = waitForSettle(ref.pid) }
        return reply
    case "batch": return try batch(request)
    case "launch_app":
        return try switchDesktopApplication(request["application"] as? String ?? "")
    case "list_windows": return listWindows(request["application"] as? String)
    case "focus_window":
        let ref = try window(request["windowId"] as? String ?? "")
        guard let app = NSRunningApplication(processIdentifier: ref.pid) else { throw DesktopFailure(code: "stale") }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ref.pid, let raw = try? focusedAttribute(ref.pid, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
           ref.element.map({ !CFEqual(raw, $0) }) ?? true, isModalWindow(WindowRef(pid: ref.pid, element: (raw as! AXUIElement))) { throw DesktopFailure(code: "focus") }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != ref.pid {
            if let identifier = app.bundleIdentifier, let url = app.bundleURL,
               NSRunningApplication.runningApplications(withBundleIdentifier: identifier).count == 1,
               NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) == url {
                _ = try switchDesktopApplication(identifier, existing: app)
            } else if !DispatchQueue.main.sync(execute: { app.activate(options: [.activateIgnoringOtherApps]) }) {
                throw DesktopFailure(code: "failed")
            }
        }
        try waitForUser()
        if let element = ref.element, !focused(ref) { AXUIElementPerformAction(element, kAXRaiseAction as CFString) }
        let deadline = Date().addingTimeInterval(0.6)
        while !focused(ref) && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        guard focused(ref) else { throw DesktopFailure(code: "focus") }
        elements.removeAll()
        return ["focused": true]
    case "take_snapshot": return try snapshot(request["windowId"] as? String ?? "", request: request)
    case "act":
        var reply = try act(request)
        if let ref = windows[request["windowId"] as? String ?? ""] { reply["settledMs"] = waitForSettle(ref.pid) }
        return reply
    case "read":
        let (_, item) = try target(request)
        let value = desktopText(attribute(item.element, kAXValueAttribute))
        let text = value.isEmpty ? item.name : value
        let offset = min(max(request["offset"] as? Int ?? 0, 0), text.count)
        let count = min(max(request["limit"] as? Int ?? 100, 1), 100) * 40
        var result: [String: Any] = ["value": String(text.dropFirst(offset).prefix(count)), "offset": offset, "truncated": text.count > offset + count]
        if text.count > offset + count { result["nextOffset"] = offset + count }
        let selected = string(item.element, kAXSelectedTextAttribute)
        if !selected.isEmpty { result["selectedText"] = String(selected.prefix(1000)) }
        return result
    default: throw DesktopFailure(code: "unsupported")
    }
}

var inputStat = stat()
if let icon = NSImage(contentsOf: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/arara-desktop.icns")) {
    NSApplication.shared.applicationIconImage = icon
}
let hasInputPipe = fstat(STDIN_FILENO, &inputStat) == 0 && (inputStat.st_mode & S_IFMT == S_IFIFO || inputStat.st_mode & S_IFMT == S_IFSOCK || inputStat.st_mode & S_IFMT == S_IFREG)
if CommandLine.arguments.contains("--permissions") || !hasInputPipe && isatty(STDIN_FILENO) == 0 {
    runDesktopLauncher()
}

for (key, _) in ProcessInfo.processInfo.environment where desktopInheritedRuntimeVariable(key) { unsetenv(key) }
signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)
let terminationQueue = DispatchQueue(label: "desktop.signals")
let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: terminationQueue)
term.setEventHandler { cancelInput() }
term.resume()
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: terminationQueue)
interrupt.setEventHandler { cancelInput() }
interrupt.resume()
let requests = OperationQueue()
requests.maxConcurrentOperationCount = 1

_ = NSApplication.shared
_ = NSWorkspace.shared
let activityMonitor: Any? = AXIsProcessTrusted() ? NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel, .keyDown, .keyUp, .flagsChanged]) { event in
    guard let cg = event.cgEvent else { return }
    activity.record(source: cg.getIntegerValueField(.eventSourceUnixProcessID), tag: cg.getIntegerValueField(.eventSourceUserData))
} : nil
let feedbackFocus = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in DesktopFeedback.shared.checkFocus(waiting: activity.waiting()) }
DispatchQueue.global(qos: .userInitiated).async {
while let line = readLine() {
    guard let data = line.data(using: .utf8), let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
    if request["action"] as? String == "stop" { cancelInput() }
    cancellation.lock()
    let generation = cancellationGeneration
    cancellation.unlock()
    requests.addOperation {
      autoreleasepool {
        var reply: [String: Any]
        do {
            guard line.utf8.count <= 64000, let data = line.data(using: .utf8), let request = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DesktopFailure(code: "unsupported") }
            cancellation.lock()
            let currentGeneration = cancellationGeneration
            if generation == currentGeneration && ["launch_app", "focus_window"].contains(request["action"] as? String ?? "") { cancelled = false }
            cancellation.unlock()
            if currentGeneration != generation && !["status", "stop"].contains(request["action"] as? String ?? "") { throw DesktopFailure(code: "cancelled") }
            reply = ["version": 1, "result": try execute(request)]
        } catch let error as DesktopFailure {
            reply = ["version": 1, "error": error.code]
        } catch {
            reply = ["version": 1, "error": "failed"]
        }
        if let data = try? JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys]), let output = String(data: data, encoding: .utf8) { print(output); fflush(stdout) }
      }
    }
}
cancelInput()
requests.waitUntilAllOperationsAreFinished()
releaseInput()
ControlNotice.shared.hide(wait: true)
DispatchQueue.main.async { exit(0) }
}
RunLoop.main.run()
