import { afterAll, beforeAll, describe, it, expect } from 'vitest';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile, spawnSync } from 'node:child_process';
import { promisify } from 'node:util';

describe.runIf(process.platform === 'darwin')('native modifier state', () => {
  let directory;
  let binary;
  beforeAll(async () => {
    directory = mkdtempSync(join(tmpdir(), 'arara-key-flags-'));
    const main = join(directory, 'main.swift');
    writeFileSync(main, 'import CoreGraphics\nprecondition(desktopModifierFlags([]).isEmpty)\nprecondition(desktopModifierFlags([5]).isEmpty)\nprecondition(desktopModifierFlags([55, 56, 5]) == [.maskCommand, .maskShift])\nprecondition(desktopModifierFlags([58, 59]) == [.maskAlternate, .maskControl])\nvar keys: Set<CGKeyCode> = [55, 56, 5]\nkeys.remove(5)\nprecondition(desktopModifierFlags(keys) == [.maskCommand, .maskShift])\nkeys.remove(55)\nprecondition(desktopModifierFlags(keys) == [.maskShift])\nkeys.remove(56)\nprecondition(desktopModifierFlags(keys).isEmpty)\n');
    writeFileSync(main, `
import Foundation
precondition(desktopChildAttributes("AXTable").contains("AXRows"))
precondition(desktopChildAttributes("AXRow").contains("AXCells"))
precondition(desktopChildAttributes("AXTabGroup").contains("AXTabs"))
precondition(desktopChildAttributes("AXWebArea").contains("AXContents"))
precondition(desktopChildAttributes("AXSecureTextField").isEmpty)
let box = CGRect(x: -100, y: 20, width: 600, height: 440)
precondition(desktopSameWindow(box, box.offsetBy(dx: 1, dy: -1)))
precondition(!desktopSameWindow(box, box.offsetBy(dx: 2, dy: 0)))
precondition(!desktopSameWindow(box, box.insetBy(dx: 0, dy: 1)))
let activity = DesktopActivity()
activity.record(source: Int64(getpid()), tag: 0, at: 1)
activity.record(source: 0, tag: DesktopActivity.marker, at: 1)
precondition(!activity.waiting(at: 1))
activity.record(source: 0, tag: 0, at: 2)
precondition(activity.waiting(at: 3.999))
activity.record(source: 0, tag: 0, at: 3.5)
precondition(activity.waiting(at: 5.499))
precondition(!activity.waiting(at: 5.5))
let live = DesktopActivity()
var released = 0
var signals = 0
let start = ProcessInfo.processInfo.systemUptime
live.record(source: 0, tag: 0)
let paused = live.waitUntilIdle(check: {}, release: { released += 1 }, heartbeat: { signals += 1 })
precondition(paused && released == 1 && signals >= 2)
precondition(ProcessInfo.processInfo.systemUptime - start >= 2)
precondition(!live.waitUntilIdle(check: {}, release: { fatalError() }, heartbeat: { fatalError() }))
enum Cancel: Error { case stopped }
live.record(source: 0, tag: 0)
do {
    _ = try live.waitUntilIdle(check: { throw Cancel.stopped }, release: { fatalError() }, heartbeat: { fatalError() })
    fatalError()
} catch Cancel.stopped {}
for (x, y, limit) in [(0, 0, 0), (1, 0, 1), (-40, 40, 1), (120, -73, 3), (-2000, 1999, 12)] {
    for reduced in [true, false] {
        let deltas = desktopScrollDeltas(x, y, reducedMotion: reduced)
        precondition(deltas.count <= (reduced ? 1 : limit))
        precondition(deltas.allSatisfy { $0.0 != 0 || $0.1 != 0 })
        precondition(deltas.map { $0.0 }.reduce(0, +) == x)
        precondition(deltas.map { $0.1 }.reduce(0, +) == y)
    }
}
precondition(desktopSearchName("Arara Code.app") == "Arara Code")
precondition(desktopSearchName("Pré-Visualização") == "Pré-Visualização")
precondition(desktopSearchName("App\\nOther").isEmpty)
precondition(desktopSearchName(String(repeating: "x", count: 121)).isEmpty)
guard let shortcut = desktopShortcutEvents(49, flags: .maskCommand) else { fatalError() }
precondition(shortcut.count == 2 && shortcut[0].type == .keyDown && shortcut[0].flags == .maskCommand)
precondition(shortcut[1].type == .keyUp && shortcut[1].flags.isEmpty)
precondition(shortcut.allSatisfy { $0.getIntegerValueField(.keyboardEventKeycode) == 49 })
precondition(desktopClassicSearch(nil))
precondition(!desktopClassicSearch("com.apple.campo"))
precondition(desktopSpotlightShortcut(nil))
precondition(desktopSpotlightShortcut(["enabled": true, "value": ["parameters": [32, 49, 1048576]]]))
precondition(!desktopSpotlightShortcut(["enabled": false]))
precondition(!desktopSpotlightShortcut(["enabled": true, "value": ["parameters": [32, 49, 0]]]))
let app = URL(fileURLWithPath: "/Applications/Target.app")
precondition(desktopSpotlightMatch(app, app))
precondition(!desktopSpotlightMatch(nil, app))
precondition(!desktopSpotlightMatch(URL(fileURLWithPath: "/tmp/Target.app"), app))
precondition(!desktopSpotlightMatch(URL(string: "https://example.org/Applications/Target.app"), app))
precondition(desktopReady(enabled: nil, busy: nil))
precondition(!desktopReady(enabled: true, busy: true))
precondition(!desktopReady(enabled: false, busy: nil))
precondition(desktopNeedsSettle(previous: "click", next: "text"))
precondition(desktopNeedsSettle(previous: "press", next: "click"))
precondition(!desktopNeedsSettle(previous: "scroll", next: "scroll"))
precondition(!desktopNeedsSettle(previous: "move", next: "click"))
precondition(!desktopNeedsSettle(previous: nil, next: "text"))
precondition(desktopSecure("AXSecureTextField", "", nil))
precondition(desktopSecure("", "AXSecureTextField", false))
precondition(desktopSecure("AXGroup", "", true))
precondition(!desktopSecure("AXWebArea", "", nil))
precondition(!desktopSettled(started: 0, lastChange: 0, now: 0.03))
precondition(desktopSettled(started: 0, lastChange: 0, now: 0.06))
precondition(!desktopSettled(started: 0, lastChange: 0.2, now: 0.25))
precondition(desktopSettled(started: 0, lastChange: 0.39, now: 0.4))
precondition(desktopSettled(started: 1, lastChange: 0, now: 1.06))
precondition(desktopInheritedRuntimeVariable("ELECTRON_RUN_AS_NODE") && desktopInheritedRuntimeVariable("VSCODE_PID") && desktopInheritedRuntimeVariable("NODE_OPTIONS"))
precondition(!desktopInheritedRuntimeVariable("PATH") && !desktopInheritedRuntimeVariable("NODE_EXTRA_CA_CERTS"))
precondition(desktopUniqueMatch([Int]()) == nil)
precondition(desktopUniqueMatch([7]) == 7)
precondition(desktopUniqueMatch([7, 8]) == nil)
for text in ["", "a", "ação 🦜 rápida", String(repeating: "x", count: 8000)] {
    let slices = desktopTextSlices(text)
    precondition(slices.joined() == text)
    precondition(slices.count <= desktopTextSliceCount)
    precondition(text.isEmpty == slices.isEmpty)
}
let changes = DesktopChangeLog()
precondition(changes.counts("label", notification: "AXValueChanged", at: 0))
precondition(changes.counts("label", notification: "AXValueChanged", at: 0.03))
precondition(!changes.counts("label", notification: "AXValueChanged", at: 0.06))
precondition(!changes.counts("label", notification: "AXValueChanged", at: 0.09))
precondition(changes.counts("other", notification: "AXValueChanged", at: 0.1))
precondition(changes.counts("label", notification: "AXLayoutChanged", at: 0.1))
precondition(changes.counts("label", notification: "AXLayoutChanged", at: 0.11))
precondition(changes.counts("label", notification: "AXLayoutChanged", at: 0.12))
precondition(changes.counts("label", notification: "AXValueChanged", at: 0.7))
for index in 0..<400 { _ = changes.counts("node-\\(index)", notification: "AXValueChanged", at: 1) }
precondition(changes.counts("node-0", notification: "AXValueChanged", at: 1.01))
`, { flag: 'a' });
    binary = join(directory, 'keys');
    await promisify(execFile)('xcrun', ['swiftc', resolve('native/macos/InputKeys.swift'), main, '-o', binary], { encoding: 'utf8', timeout: 90000 });
  }, 100000);
  afterAll(() => { if (directory) rmSync(directory, { recursive: true }); });
  it('waits for idle, honors cancellation and preserves chord modifiers and scroll distances', () => {
    const tested = spawnSync(binary, [], { encoding: 'utf8', timeout: 6000 });
    expect(tested.status, tested.stderr).toBe(0);
  });
});
