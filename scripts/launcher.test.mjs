import { afterAll, beforeAll, describe, it, expect } from 'vitest';
import { copyFileSync, mkdtempSync, mkdirSync, writeFileSync, rmSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile, spawnSync } from 'node:child_process';
import { promisify } from 'node:util';

const harness = `import AppKit
let arguments = CommandLine.arguments
if Bundle.main.bundleIdentifier?.hasPrefix("test.arara.launcher.") == true {
    NSApplication.shared.run()
    exit(0)
}
switch arguments[1] {
case "restart":
    _ = NSApplication.shared
    let target = URL(fileURLWithPath: arguments[2])
    let consumer = DesktopConsumer(id: "code", bundleIdentifier: arguments[3], label: "launcher.code", screenDetail: "launcher.screen.code")
    openDesktopConsumer(consumer, target, restart: false) { started in
        guard started, let first = runningDesktopConsumer(consumer, target) else { exit(3) }
        let launcher = DesktopLauncher(consumers: [(consumer, target)])
        func hasApply(_ view: NSView) -> Bool {
            if let button = view as? NSButton { return button.title == "launcher.apply" }
            return view.subviews.contains(where: hasApply)
        }
        guard !hasApply(launcher.contentView(installed: true, embedded: true, granted: Set(DesktopGrant.allCases))) else { _ = first.terminate(); exit(4) }
        openDesktopConsumer(consumer, target, restart: true) { restarted in
            guard restarted, let second = runningDesktopConsumer(consumer, target) else { _ = first.terminate(); exit(5) }
            _ = second.terminate()
            print(first.isTerminated && second.processIdentifier != first.processIdentifier ? "reopened" : "failed")
            exit(0)
        }
    }
    RunLoop.main.run()
case "consumers":
    let found = installedDesktopConsumers(in: arguments.dropFirst(2).map { URL(fileURLWithPath: $0) })
    print(found.map { "\\($0.0.id)=\\($0.1.lastPathComponent)" }.joined(separator: ","))
case "fallback":
    let found = installedDesktopConsumers(in: []) { $0 == "br.app.code.arara.vibes" ? URL(fileURLWithPath: "/Volumes/Vibes/Arara Vibes.app") : nil }
    print(found.map { $0.0.id }.joined(separator: ","))
case "installed":
    let home = URL(fileURLWithPath: arguments[2])
    print([URL(fileURLWithPath: "/Applications/Arara Desktop.app"), home.appendingPathComponent("Applications/Arara Desktop.app"), URL(fileURLWithPath: "/tmp/dist/Arara Desktop.app"), URL(fileURLWithPath: "/Applications/Arara Code.app/Contents/Helpers/Arara Desktop.app"), home.appendingPathComponent("Applications/Arara Code.app/Contents/Helpers/Arara Desktop.app"), URL(fileURLWithPath: "/tmp/dist/Arara Code.app/Contents/Helpers/Arara Desktop.app"), URL(fileURLWithPath: "/Applications/Arara Code.app/Contents/Resources/Arara Desktop.app"), URL(fileURLWithPath: "/Applications/Folder/Contents/Helpers/Arara Desktop.app")].map { desktopInApplications($0, home: home) })
case "reveal":
    print(desktopRevealTarget(URL(fileURLWithPath: arguments[2])).path)
case "catalog":
    let catalog = desktopCatalog(URL(fileURLWithPath: arguments[2]), languages: [arguments[3]])
    print(catalog["launcher.code"] ?? "missing")
case "repair":
    for grant in DesktopGrant.allCases {
        precondition(grant.repairArguments(bundle: nil, authorized: false) == nil)
        precondition(grant.repairArguments(bundle: "com.arara.code", authorized: false) == nil)
        precondition(grant.repairArguments(bundle: "br.app.code.arara.desktop", authorized: true) == nil)
        print(grant.repairArguments(bundle: "br.app.code.arara.desktop", authorized: false)!.joined(separator: " "))
    }
case "panes":
    for grant in DesktopGrant.allCases { print(grant.pane.absoluteString) }
case "flow":
    func report(_ action: DesktopSetupAction?) {
        switch action {
        case .reveal: print("reveal")
        case .open(let grant): print(grant.title)
        case .finish: print("finish")
        case nil: print("idle")
        }
    }
    var flow = DesktopSetupFlow()
    report(flow.advance(installed: true, granted: []))
    flow.start()
    report(flow.advance(installed: false, granted: []))
    report(flow.advance(installed: true, granted: []))
    flow.start()
    report(flow.advance(installed: true, granted: []))
    report(flow.advance(installed: true, granted: []))
    report(flow.advance(installed: true, granted: [.accessibility]))
    report(flow.advance(installed: true, granted: [.accessibility]))
    report(flow.advance(installed: true, granted: [.accessibility, .screen]))
    report(flow.advance(installed: true, granted: [.accessibility]))
    flow.start()
    report(flow.advance(installed: true, granted: [.screen]))
case "actions":
    _ = NSApplication.shared
    let catalog = desktopCatalog(URL(fileURLWithPath: arguments[2]), languages: [arguments[3]])
    let launcher = DesktopLauncher(consumers: desktopConsumers.map { ($0, URL(fileURLWithPath: "/tmp")) }, catalog: catalog)
    func titles(_ view: NSView) -> [String] {
        if let button = view as? NSButton, !button.title.isEmpty { return [button.title] }
        return view.subviews.flatMap(titles)
    }
    print(titles(launcher.contentView(installed: true, embedded: true, granted: Set(DesktopGrant.allCases))).joined(separator: ","))
case "layout":
    let catalog = desktopCatalog(URL(fileURLWithPath: arguments[2]), languages: [arguments[3]])
    let launcher = DesktopLauncher(consumers: desktopConsumers.filter { arguments.count > 5 && $0.id == arguments[5] }.map { ($0, URL(fileURLWithPath: "/tmp")) }, catalog: catalog)
    let content = launcher.contentView(installed: arguments[4] == "installed" || arguments[4] == "host", embedded: ["host", "embedded"].contains(arguments[4]), granted: Set(DesktopGrant.allCases.filter { arguments[6].contains(String($0.rawValue)) }))
    let progress = content.arrangedSubviews.compactMap { $0 as? NSProgressIndicator }.first!
    print(progress.doubleValue)
    func labels(_ view: NSView) -> [String] {
        if let field = view as? NSTextField { return [field.stringValue] }
        return view.subviews.flatMap(labels)
    }
    print(labels(content).joined(separator: "\\n"))
case "drag":
    let url = URL(fileURLWithPath: arguments[2])
    let card = DesktopDragCard(applicationURL: url, instruction: "launcher.drag", destination: "launcher.drag.destination")
    precondition(DesktopBadge.radius == 21 && DesktopBadge.dockRadius == 17.5)
    precondition(card.fittingSize.height >= 74)
    card.frame = NSRect(x: 12, y: 12, width: 356, height: card.fittingSize.height)
    for x in [13, 45, 190, 332, 367] {
        precondition(card.hitTest(NSPoint(x: x, y: 40)) === card)
    }
    precondition(card.hitTest(.zero) == nil)
    precondition(!card.mouseDownCanMoveWindow)
    let board = NSPasteboard.withUniqueName()
    precondition(board.writeObjects([card.applicationURL as NSURL]))
    precondition(NSURL(from: board) == url as NSURL)
    print("file-url")
case "download":
    print(desktopDownloadURL.absoluteString)
default:
    exit(2)
}
`;

const app = (directory, name, identifier) => {
  const contents = join(directory, `${name}.app`, 'Contents');
  mkdirSync(contents, { recursive: true });
  writeFileSync(join(contents, 'Info.plist'), `<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>${identifier}</string></dict></plist>`);
};

describe.runIf(process.platform === 'darwin')('desktop launcher', () => {
  let directory;
  let binary;
  const run = (...args) => {
    const result = spawnSync(binary, args, { encoding: 'utf8', timeout: 3000 });
    expect(result.status, result.stderr).toBe(0);
    return result.stdout.trim();
  };
  beforeAll(async () => {
    directory = mkdtempSync(join(tmpdir(), 'arara-launcher-'));
    const main = join(directory, 'main.swift');
    writeFileSync(main, harness);
    binary = join(directory, 'launcher');
    await promisify(execFile)('xcrun', ['swiftc', resolve('native/macos/DesktopBadge.swift'), resolve('native/macos/Launcher.swift'), main, '-o', binary], { encoding: 'utf8', timeout: 90000 });
  }, 100000);
  afterAll(() => { if (directory) rmSync(directory, { recursive: true }); });

  it('quits and reopens the same disposable app with a fresh PID', () => {
    const id = 'test.arara.launcher.' + process.pid;
    const bundle = join(directory, 'Fixture.app');
    app(directory, 'Fixture', id);
    const contents = join(bundle, 'Contents');
    const plist = join(contents, 'Info.plist');
    writeFileSync(plist, readFileSync(plist, 'utf8').replace('</dict>', '<key>CFBundleExecutable</key><string>Fixture</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict>'));
    mkdirSync(join(contents, 'MacOS'));
    copyFileSync(binary, join(contents, 'MacOS', 'Fixture'));
    const result = spawnSync(binary, ['restart', bundle, id], { encoding: 'utf8', timeout: 15000 });
    expect(result.status, result.stderr).toBe(0);
    expect(result.stdout.trim()).toBe('reopened');
  }, 20000);

  it('offers only the installed consumers, Code before Vibes', () => {
    const none = join(directory, 'none');
    const code = join(directory, 'code');
    const both = join(directory, 'both');
    const user = join(directory, 'user');
    mkdirSync(none);
    app(code, 'Arara Code', 'com.arara.code');
    app(code, 'Other', 'com.example.other');
    app(both, 'Arara Vibes', 'br.app.code.arara.vibes');
    app(both, 'Arara Code', 'com.arara.code');
    app(user, 'Vibes Host', 'br.app.code.arara.vibes.host');
    expect(run('consumers', none)).toBe('');
    expect(run('consumers', code)).toBe('code=Arara Code.app');
    expect(run('consumers', both)).toBe('code=Arara Code.app,vibes=Arara Vibes.app');
    expect(run('consumers', user)).toBe('');
    expect(run('consumers', join(directory, 'missing'), code)).toBe('code=Arara Code.app');
  });

  it('uses the system lookup only for consumers missing from Applications', () => {
    expect(run('fallback')).toBe('vibes');
  });

  it('recognizes the Applications folders', () => {
    expect(run('installed', join(directory, 'home'))).toBe('[true, true, false, true, true, false, false, false]');
    expect(run('reveal', '/tmp/dist/Arara Desktop.app')).toBe('/tmp/dist/Arara Desktop.app');
    expect(run('reveal', '/tmp/Downloads/Arara Code.app/Contents/Helpers/Arara Desktop.app')).toBe('/tmp/Downloads/Arara Code.app');
  });

  it('opens privacy panes directly without triggering a second system request', () => {
    expect(run('panes').split('\n').map(url => new URL(url).search)).toEqual(['?Privacy_Accessibility', '?Privacy_ScreenCapture']);
    expect(readFileSync('native/macos/Launcher.swift', 'utf8')).not.toMatch(/CGRequestScreenCaptureAccess|AXIsProcessTrustedWithOptions/);
  });

  it('limits manual repair to a missing helper permission', () => {
    expect(run('repair').split('\n')).toEqual(['reset Accessibility br.app.code.arara.desktop', 'reset ScreenCapture br.app.code.arara.desktop']);
  });

  it('opens each missing permission once during setup and stops after completion', () => {
    expect(run('flow').split('\n')).toEqual([
      'idle', 'reveal', 'idle',
      'launcher.accessibility', 'idle', 'launcher.screen', 'idle',
      'finish', 'idle', 'launcher.accessibility',
    ]);
  });

  it('renders the installation step only when needed and orders permissions in all catalogs', () => {
    const locales = resolve('src/locales');
    for (const language of ['en', 'pt', 'es']) {
      const catalog = JSON.parse(readFileSync(join(locales, `${language}.json`), 'utf8'));
      expect(run('actions', locales, language)).toBe('');
      for (const [location, grants, progress, keys] of [
        ['standalone', '', 0.5, ['launcher.install', 'launcher.move']],
        ['embedded', '01', 0.5, ['launcher.install', 'launcher.move.host']],
        ['installed', '', 0.5, ['launcher.accessibility', 'launcher.accessibility.detail']],
        ['installed', '1', 1.5, ['launcher.accessibility', 'launcher.accessibility.detail']],
        ['installed', '0', 1.5, ['launcher.screen', 'launcher.screen.detail']],
        ['host', '0', 1.5, ['launcher.screen', 'launcher.screen.detail']],
        ['installed', '01', 2, ['launcher.complete']],
      ]) {
        for (const consumer of ['', 'code', 'vibes']) {
          const [value, ...labels] = run('layout', locales, language, location, consumer, grants).split('\n');
          expect(Number(value)).toBe(progress);
          expect(labels).toEqual(['desktop.name', ...(['installed', 'host'].includes(location) && keys[0] !== 'launcher.complete' ? [...keys, 'launcher.drag', 'launcher.drag.destination', 'launcher.update'] : keys), 'launcher.failed'].map(key =>
            catalog[key === 'consumer' ? 'launcher.screen.' + (consumer || 'detail') : key]));
        }
      }
    }
  }, 30000);

  it('exports the nested helper file URL for dragging without moving it', () => {
    const target = '/Applications/Arara Code.app/Contents/Helpers/Arara Desktop.app';
    expect(run('drag', target)).toBe('file-url');
  });

  it('reads the launcher labels in each language and redirects downloads to the site', () => {
    const locales = resolve('src/locales');
    expect(run('catalog', locales, 'pt-BR')).toBe(JSON.parse(readFileSync(join(locales, 'pt.json'), 'utf8'))['launcher.code']);
    expect(run('catalog', locales, 'es-MX')).toBe('Usar en Arara Code');
    expect(run('catalog', locales, 'de-DE')).toBe('Use in Arara Code');
    expect(run('download')).toBe('https://code.app.br');
  });
});
