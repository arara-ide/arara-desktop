import { afterAll, beforeAll, describe, it, expect } from 'vitest';
import { mkdirSync, mkdtempSync, writeFileSync, rmSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile, spawnSync } from 'node:child_process';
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
    'swiftc', ...flags, resolve('native/macos/Notice.swift'), main, '-o', output,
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
    writeFileSync(main, 'import AppKit\nfunc desktopCatalog() -> [String: String] { ["control.notice": "Arara está controlando este computador"] }\n_ = NSApplication.shared\nControlNotice.shared.show()\nRunLoop.main.run(until: Date().addingTimeInterval(0.6))\nguard let panel = NSApp.windows.first(where: { $0 is NoticePanel }), let screen = panel.screen?.visibleFrame else { exit(2) }\nprecondition(panel.isVisible && panel.alphaValue == 1 && panel.ignoresMouseEvents && !panel.canBecomeKey)\nprecondition(panel.level.rawValue == NSWindow.Level.screenSaver.rawValue - 1)\nprecondition(panel.collectionBehavior.contains(.canJoinAllSpaces))\nprecondition(abs(panel.frame.minX - screen.minX - 16) < 1 && abs(panel.frame.minY - screen.minY - 16) < 1)\nprint(panel.contentView.map { String(describing: type(of: $0)) } ?? "")\nDispatchQueue.global().async { ControlNotice.shared.hide(wait: true); DispatchQueue.main.async { precondition(panel.alphaValue == 0 && !panel.isVisible); exit(0) } }\nRunLoop.main.run(until: Date().addingTimeInterval(2))\nexit(3)\n');
    const visible = join(directory, 'visible');
    await compile(main, visible);
    const tested = spawnSync(visible, [], { encoding: 'utf8', timeout: 8000 });
    expect(tested.status, tested.stderr + tested.stdout).toBe(0);
    expect(tested.stdout.trim()).toMatch(/NSGlassEffectView|NSVisualEffectView/);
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
