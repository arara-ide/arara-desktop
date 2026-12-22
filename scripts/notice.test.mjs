import { afterAll, beforeAll, describe, it, expect } from 'vitest';
import { copyFileSync, mkdirSync, mkdtempSync, writeFileSync, rmSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile, spawnSync } from 'node:child_process';
import { copyBrowserCursor } from './browser-cursor.mjs';
import { promisify } from 'node:util';

describe('control notice catalog', () => {
  it('has the notice text in every language', () => {
    for (const language of ['en', 'pt', 'es']) expect(JSON.parse(readFileSync(`src/locales/${language}.json`, 'utf8'))['control.notice']).toMatch(/Arara/);
  });
});

describe.runIf(process.platform === 'darwin')('control notice placement', () => {
  let directory;
  let binary;
  const compile = (main, output, flags = []) => promisify(execFile)('xcrun', [
    'swiftc', ...flags, resolve('native/macos/DesktopBadge.swift'), resolve('native/macos/Notice.swift'), main, '-o', output,
  ], { encoding: 'utf8', timeout: 90000 });
  beforeAll(async () => {
    directory = mkdtempSync(join(tmpdir(), 'arara-notice-'));
    const main = join(directory, 'main.swift');
    writeFileSync(main, 'import AppKit\nfunc desktopCatalog() -> [String: String] { [:] }\nlet frame = noticeFrame(screen: CGRect(x: 100, y: 25, width: 1440, height: 875), content: CGSize(width: 300, height: 36), margin: 16)\nprecondition(frame == CGRect(x: 116, y: 41, width: 300, height: 36))\nlet negative = noticeFrame(screen: CGRect(x: -1920, y: -200, width: 1920, height: 1080), content: CGSize(width: 200, height: 30), margin: 16)\nprecondition(negative.minX == -1904 && negative.minY == -184)\n_ = NSApplication.shared\nControlNotice.shared.show()\nControlNotice.shared.hide(wait: false)\nRunLoop.main.run(until: Date().addingTimeInterval(0.5))\nprecondition(NSApp.windows.isEmpty)\n');
    binary = join(directory, 'notice');
    await compile(main, binary);
  }, 100000);
  it('fades a click-through panel in at the bottom-left and out on stop', async () => {
    mkdirSync(join(directory, 'visible-src'));
    const main = join(directory, 'visible-src', 'main.swift');
    writeFileSync(main, 'import AppKit\nfunc desktopCatalog() -> [String: String] { ["control.notice": "Arara está controlando este computador", "desktop.name": "Arara Desktop", "control.active": "Active", "control.waiting": "Waiting"] }\n_ = NSApplication.shared\nControlNotice.shared.show()\nlet deadline = Date().addingTimeInterval(2)\nwhile Date() < deadline && !NSApp.windows.contains(where: { $0 is NoticePanel && $0.isVisible && $0.alphaValue == 1 }) {\n    RunLoop.main.run(until: Date().addingTimeInterval(0.02))\n}\nguard let panel = NSApp.windows.first(where: { $0 is NoticePanel }), let screen = panel.screen?.visibleFrame else { exit(2) }\nprecondition(panel.isVisible && panel.alphaValue == 1 && panel.ignoresMouseEvents && !panel.canBecomeKey)\n#if compiler(>=6.2)\nif #available(macOS 26.0, *) {\n    guard let glass = panel.contentView as? NSGlassEffectView else { exit(7) }\n    precondition(glass.style == .regular && glass.tintColor == nil && glass.cornerRadius == DesktopBadge.radius)\n}\n#endif\nprecondition(panel.level.rawValue == NSWindow.Level.screenSaver.rawValue - 1)\nprecondition(panel.collectionBehavior.contains(.canJoinAllSpaces))\nprecondition(abs(panel.frame.minX - screen.minX - 16) < 1 && abs(panel.frame.minY - screen.minY - 16) < 1)\nfunc descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }\nlet views = descendants(panel.contentView!)\nguard let image = views.compactMap({ $0 as? NSImageView }).first(where: { $0.image != nil }), let content = views.compactMap({ $0 as? NoticeContent }).first else { exit(4) }\nlet labels = views.compactMap { $0 as? NSTextField }\nprecondition(content.dock.minX == content.dock.minY && content.dock.width == content.dock.height)\nprecondition(DesktopBadge.dockRadius == (DesktopBadge.radius - content.dock.minX + content.dock.width / 2) / 2)\nprecondition(image.frame == content.dock.insetBy(dx: 8, dy: 8) && image.frame.width == 28)\nprecondition(labels.count == 2 && labels.allSatisfy { $0.frame.minX >= content.dock.maxX + 8 })\nguard let dock = ControlNotice.shared.dockPoint(waiting: true) else { exit(5) }\nprecondition(content.waiting && labels.contains { $0.stringValue == "Waiting" })\nlet local = content.convert(panel.convertPoint(fromScreen: CGPoint(x: dock.x, y: NSScreen.screens[0].frame.maxY - dock.y)), from: nil)\nprecondition(image.frame.contains(local))\nprecondition(image.frame.contains(CGPoint(x: local.x + 14, y: local.y - 17)))\nfunc settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.48)) }\nsettle()\nprecondition(content.pauseProgress == 1 && image.alphaValue == 0)\nprecondition(ControlNotice.shared.dockPoint(waiting: false) == dock)\nprecondition(!content.waiting && labels.contains { $0.stringValue == "Active" })\nif !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {\n    RunLoop.main.run(until: Date().addingTimeInterval(0.12))\n    precondition(content.pauseProgress > 0 && content.pauseProgress < 1)\n    let partial = content.pauseProgress\n    content.waiting = true\n    precondition(content.pauseProgress == partial)\n    settle()\n    precondition(content.pauseProgress == 1)\n    content.waiting = false\n}\nsettle()\nprecondition(content.pauseProgress == 0 && image.alphaValue == 1)\nprint(panel.contentView.map { String(describing: type(of: $0)) } ?? "")\nDispatchQueue.global().async { ControlNotice.shared.hide(wait: true); DispatchQueue.main.async { precondition(panel.alphaValue == 0 && !panel.isVisible); exit(0) } }\nRunLoop.main.run(until: Date().addingTimeInterval(2))\nexit(3)\n');
    copyFileSync('assets/arara.svg', join(directory, 'arara.svg'));
    const visible = join(directory, 'visible');
    await compile(main, visible);
    const tested = spawnSync(visible, [], { encoding: 'utf8', timeout: 8000 });
    expect(tested.status, tested.stderr + tested.stdout).toBe(0);
    expect(tested.stdout.trim()).toMatch(/NSGlassEffectView|NSVisualEffectView/);
  }, 100000);
  it('keeps the AI activity on one fixed line and restores the latest title after a pause', async () => {
    const folder = join(directory, 'activity');
    mkdirSync(folder);
    const main = join(folder, 'main.swift');
    writeFileSync(main, `import AppKit
import QuartzCore
func desktopCatalog() -> [String: String] { ["control.notice": "Fixture", "control.active": "Default", "control.waiting": "Paused"] }
_ = NSApplication.shared
let notice = ControlNotice.shared
func run(_ duration: Double) { RunLoop.main.run(until: Date().addingTimeInterval(duration)) }
func content(_ view: NSView) -> NoticeContent? {
    if let found = view as? NoticeContent { return found }
    for child in view.subviews { if let found = content(child) { return found } }
    return nil
}
notice.show(activityTitle: "Reading settings")
run(0.45)
guard let panel = NSApp.windows.first(where: { $0 is NoticePanel }), let view = content(panel.contentView!),
      let detail = view.subviews.compactMap({ $0 as? NSTextField }).first(where: { $0.stringValue == "Reading settings" }) else { exit(2) }
let frame = panel.frame
let line = detail.frame
precondition(frame.size == CGSize(width: 312, height: 60))
precondition(detail.maximumNumberOfLines == 1 && detail.lineBreakMode == .byTruncatingTail && detail.font?.pointSize == 12)
let long = String(repeating: "Adjusting settings ", count: 5).trimmingCharacters(in: .whitespaces)
notice.show(activityTitle: long)
run(0.06)
precondition(detail.stringValue == long && detail.frame == line && panel.frame == frame && detail.intrinsicContentSize.width > line.width)
if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
    guard let animation = detail.layer?.animation(forKey: "status") as? CAAnimationGroup else { exit(3) }
    precondition(animation.duration == 0.32 && animation.animations?.count == 3)
    precondition(detail.layer?.filters?.count == 1)
}
run(0.45)
precondition(view.subviews.compactMap { $0 as? NSTextField }.count == 2)
notice.show(activityTitle: long)
run(0.04)
precondition(detail.layer?.animation(forKey: "status") == nil)
_ = notice.dockPoint(waiting: true)
notice.show(activityTitle: "Checking settings")
run(0.04)
precondition(detail.stringValue == "Paused")
_ = notice.dockPoint(waiting: false)
run(0.45)
precondition(detail.stringValue == "Checking settings" && panel.frame == frame)
view.setActivity(String(repeating: "x", count: 97), animated: false)
precondition(detail.stringValue == "Default")
precondition(ControlNotice.idleDuration == 15)
var idleCount = 0
notice.endUse(after: 0.1) { idleCount += 1 }
notice.beginUse()
run(0.25)
precondition(panel.isVisible && idleCount == 0)
notice.endUse(after: 0.1) { idleCount += 1 }
run(0.55)
precondition(!panel.isVisible && idleCount == 1)
notice.hide()
run(0.4)
notice.show()
run(0.4)
precondition(detail.stringValue == "Default")
`);
    const binary = join(folder, 'activity');
    await compile(main, binary);
    const tested = spawnSync(binary, [], { encoding: 'utf8', timeout: 10000 });
    expect(tested.status, tested.stderr).toBe(0);
  }, 100000);
  it('returns the WebKit pointer to the logo after a move and during user activity', async () => {
    const folder = join(directory, 'parking');
    const resources = join(folder, 'Contents/Resources');
    mkdirSync(resources, { recursive: true });
    copyBrowserCursor(resources);
    copyFileSync('assets/cursor.html', join(resources, 'cursor.html'));
    copyFileSync('assets/arara.svg', join(resources, 'arara.svg'));
    const main = join(folder, 'main.swift');
    writeFileSync(main, `import AppKit
import WebKit
func desktopCatalog() -> [String: String] { ["control.notice": "Fixture"] }
_ = NSApplication.shared
ControlNotice.shared.show()
let feedback = DesktopFeedback.shared
var phase = "WebKit startup"
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((phase + ": " + message).utf8))
    exit(1)
}
func verify(_ point: CGPoint, _ done: @escaping () -> Void) {
    guard let panel = NSApp.windows.first(where: { $0 is FeedbackPanel && $0.isVisible }),
          let view = panel.contentView as? WKWebView else { fail("Missing visible WebKit panel") }
    func retry() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { verify(point, done) } }
    if view.isLoading { retry(); return }
    view.evaluateJavaScript("AraraCursor.visible && AraraCursor.position") { value, error in
        if let error { fail(error.localizedDescription) }
        guard let position = value as? [String: Double],
              let x = position["x"], let y = position["y"],
              abs(x + panel.frame.minX - point.x) < 1,
              abs(y + NSScreen.screens[0].frame.maxY - panel.frame.maxY - point.y) < 1 else {
            retry()
            return
        }
        done()
    }
}
func verifyDock(waiting: Bool, done: @escaping () -> Void) {
    feedback.checkFocus(waiting: waiting)
    guard let dock = ControlNotice.shared.dockPoint(waiting: waiting) else { fail("Missing dock") }
    let timer = waiting ? nil : Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
        feedback.checkFocus(waiting: false)
    }
    verify(dock) {
        timer?.invalidate()
        done()
    }
}
func moveAndReturn(_ point: CGPoint, waiting: Bool, done: @escaping () -> Void) {
    phase = "move to " + String(describing: point)
    guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { fail("No active app") }
    DispatchQueue.global().async {
        feedback.move(point, pid: pid)
        DispatchQueue.main.async {
            verify(point) {
                phase = waiting ? "return during user activity" : "idle return"
                verifyDock(waiting: waiting, done: done)
            }
        }
    }
}
DispatchQueue.main.async {
    verifyDock(waiting: true) {
        feedback.checkFocus(waiting: false)
        moveAndReturn(CGPoint(x: 300, y: 300), waiting: false) {
            moveAndReturn(CGPoint(x: 450, y: 310), waiting: true) { exit(0) }
        }
    }
}
RunLoop.main.run(until: Date().addingTimeInterval(9))
fail("Timed out")
`);
    const binary = join(folder, 'parking');
    await compile(main, binary, [resolve('native/macos/Feedback.swift')]);
    const tested = spawnSync(binary, [], { encoding: 'utf8', timeout: 12000 });
    expect(tested.status, tested.stderr).toBe(0);
  }, 100000);
  it('uses the HUD material when compiled without glass support', async () => {
    const legacy = join(directory, 'legacy');
    mkdirSync(legacy);
    const main = join(legacy, 'main.swift');
    writeFileSync(main, `import AppKit
func desktopCatalog() -> [String: String] { ["control.notice": "Fixture"] }
_ = NSApplication.shared
ControlNotice.shared.show()
DispatchQueue.main.async {
    guard let panel = NSApp.windows.first(where: { $0 is NoticePanel }),
          let blur = panel.contentView as? NSVisualEffectView else { exit(2) }
    precondition(blur.material == .hudWindow && blur.state == .active)
    exit(0)
}
RunLoop.main.run(until: Date().addingTimeInterval(2))
exit(3)
`);
    const executable = join(legacy, 'notice');
    await compile(main, executable, ['-D', 'ARARA_LEGACY_APPKIT']);
    const tested = spawnSync(executable, [], { encoding: 'utf8', timeout: 5000 });
    expect(tested.status, tested.stderr).toBe(0);
  }, 100000);
  afterAll(() => { if (directory) rmSync(directory, { recursive: true }); });
  it('anchors to the bottom-left of the visible frame and stays hidden without text', () => {
    const tested = spawnSync(binary, [], { encoding: 'utf8', timeout: 5000 });
    expect(tested.status, tested.stderr).toBe(0);
  });
});
