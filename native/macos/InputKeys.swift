import CoreGraphics
import Foundation

let desktopModifierCodes: [CGKeyCode: CGEventFlags] = [55: .maskCommand, 56: .maskShift, 58: .maskAlternate, 59: .maskControl]

func desktopModifierFlags(_ keys: Set<CGKeyCode>) -> CGEventFlags {
    keys.reduce(into: CGEventFlags()) { flags, key in flags.formUnion(desktopModifierCodes[key] ?? []) }
}

let desktopSettleQuiet = 0.06
let desktopSettleLimit = 0.4

func desktopSettled(started: Double, lastChange: Double, now: Double) -> Bool {
    now - started >= desktopSettleLimit || now - max(started, lastChange) >= desktopSettleQuiet
}

func desktopUniqueMatch<T>(_ candidates: [T]) -> T? {
    candidates.count == 1 ? candidates[0] : nil
}

let desktopContentNotifications: Set<String> = ["AXValueChanged", "AXSelectedTextChanged"]
let desktopRepeatWindow = 0.25
let desktopRepeatLimit = 2

final class DesktopChangeLog {
    private var recent: [String: [Double]] = [:]

    func counts(_ source: String, notification: String, at now: Double) -> Bool {
        guard desktopContentNotifications.contains(notification) else { return true }
        let key = "\(source):\(notification)"
        let times = (recent[key] ?? []).filter { now - $0 < desktopRepeatWindow }
        recent[key] = Array((times + [now]).suffix(desktopRepeatLimit))
        if recent.count > 256 { recent = [key: recent[key]!] }
        return times.count < desktopRepeatLimit
    }
}

let desktopTextSliceCount = 16

func desktopTextSlices(_ text: String) -> [String] {
    let characters = Array(text)
    let step = max(1, Int((Double(characters.count) / Double(desktopTextSliceCount)).rounded(.up)))
    return stride(from: 0, to: characters.count, by: step).map { String(characters[$0..<min(characters.count, $0 + step)]) }
}

func desktopScrollDeltas(_ dx: Int, _ dy: Int, reducedMotion: Bool) -> [(Int, Int)] {
    let steps = reducedMotion ? 1 : min(12, max(1, (max(abs(dx), abs(dy)) + 39) / 40))
    var movedX = 0
    var movedY = 0
    var deltas: [(Int, Int)] = []
    for step in 1...steps {
        let remaining = 1 - Double(step) / Double(steps)
        let eased = 1 - remaining * remaining * remaining
        let nextX = Int((Double(dx) * eased).rounded())
        let nextY = Int((Double(dy) * eased).rounded())
        if nextX != movedX || nextY != movedY {
            deltas.append((nextX - movedX, nextY - movedY))
            movedX = nextX
            movedY = nextY
        }
    }
    return deltas
}

func desktopSecure(_ role: String, _ subrole: String, _ protected: @autoclosure () -> Bool?) -> Bool {
    role.contains("Secure") || subrole.contains("Secure") || protected() == true
}

func desktopReady(enabled: Bool?, busy: Bool?) -> Bool {
    enabled != false && busy != true
}

func desktopNeedsSettle(previous: String?, next: String?) -> Bool {
    guard let previous, next != "move", next != "relative_move" else { return false }
    switch previous {
    case "click", "press", "focus", "set_value": return true
    case "scroll", "keys", "text": return previous != next
    default: return false
    }
}

func desktopSearchName(_ displayName: String) -> String {
    let name = displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
    guard name.count <= 120, !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return "" }
    return name.trimmingCharacters(in: .whitespacesAndNewlines)
}

func desktopShortcutEvents(_ code: CGKeyCode, flags: CGEventFlags) -> [CGEvent]? {
    guard let source = CGEventSource(stateID: .privateState),
          let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return nil }
    down.flags = flags
    up.flags = []
    return [down, up]
}

func desktopClassicSearch(_ provider: String?) -> Bool {
    provider != "com.apple.campo"
}

func desktopSpotlightShortcut(_ shortcut: [String: Any]?) -> Bool {
    guard let shortcut else { return true }
    let keys = (shortcut["value"] as? [String: Any])?["parameters"] as? [Int]
    return shortcut["enabled"] as? Bool == true && keys == [32, 49, Int(CGEventFlags.maskCommand.rawValue)]
}

func desktopSpotlightMatch(_ selection: URL?, _ application: URL) -> Bool {
    guard let selection, selection.isFileURL else { return false }
    return selection.standardizedFileURL.path == application.standardizedFileURL.path
}

final class DesktopActivity {
    static let marker: Int64 = 0x4152415241
    private let lock = NSLock()
    private var until: TimeInterval = 0

    func record(source: Int64, tag: Int64, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard source != Int64(getpid()), tag != Self.marker else { return }
        lock.lock()
        until = max(until, now + 2)
        lock.unlock()
    }

    func waitUntilIdle(check: () throws -> Void, release: () -> Void, heartbeat: () -> Void) rethrows -> Bool {
        var paused = false
        var nextSignal: TimeInterval = 0
        while waiting() {
            try check()
            if !paused { release(); paused = true }
            let now = ProcessInfo.processInfo.systemUptime
            if now >= nextSignal {
                heartbeat()
                nextSignal = now + 1
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        try check()
        return paused
    }

    func waiting(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return now < until
    }
}

extension CGEvent {
    func postDesktopEvent(to pid: pid_t? = nil) {
        setIntegerValueField(.eventSourceUserData, value: DesktopActivity.marker)
        if let pid { postToPid(pid) }
        else { post(tap: .cghidEventTap) }
    }
}

func desktopSameWindow(_ rect: CGRect, _ box: CGRect) -> Bool {
    abs(rect.minX - box.minX) < 2 && abs(rect.minY - box.minY) < 2 && abs(rect.width - box.width) < 2 && abs(rect.height - box.height) < 2
}

func desktopChildAttributes(_ role: String) -> [String] {
    switch role {
    case "AXTable", "AXOutline", "AXList": return ["AXRows", "AXVisibleRows", "AXColumns", "AXVisibleChildren"]
    case "AXRow", "AXColumn": return ["AXCells", "AXVisibleCells", "AXRows", "AXVisibleChildren"]
    case "AXTabGroup": return ["AXTabs", "AXContents", "AXVisibleChildren"]
    case "AXScrollArea", "AXWebArea", "AXGroup", "AXSplitGroup": return ["AXContents", "AXVisibleChildren"]
    case "AXMenuBar", "AXMenu", "AXMenuItem", "AXMenuBarItem", "AXToolbar": return ["AXVisibleChildren"]
    default: return []
    }
}

func desktopInheritedRuntimeVariable(_ key: String) -> Bool {
    key.hasPrefix("ELECTRON_") || key.hasPrefix("VSCODE_") || key == "NODE_OPTIONS"
}
