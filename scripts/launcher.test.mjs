import { afterAll, beforeAll, describe, it, expect } from 'vitest';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile, spawnSync } from 'node:child_process';
import { promisify } from 'node:util';

const harness = `import AppKit
let arguments = CommandLine.arguments
switch arguments[1] {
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
case "layout":
    let catalog = desktopCatalog(URL(fileURLWithPath: arguments[2]), languages: [arguments[3]])
    let launcher = DesktopLauncher(consumers: [], catalog: catalog)
    let content = launcher.contentView(installed: arguments[4] == "installed", embedded: arguments[4] == "embedded")
    func labels(_ view: NSView) -> [String] {
        if let field = view as? NSTextField { return [field.stringValue] }
        return view.subviews.flatMap(labels)
    }
    print(labels(content).joined(separator: "\\n"))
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
    await promisify(execFile)('xcrun', ['swiftc', resolve('native/macos/Launcher.swift'), main, '-o', binary], { encoding: 'utf8', timeout: 90000 });
  }, 100000);
  afterAll(() => { if (directory) rmSync(directory, { recursive: true }); });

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
      for (const [location, move] of [['installed'], ['standalone', 'launcher.move'], ['embedded', 'launcher.move.host']]) {
        const labels = run('layout', locales, language, location).split('\n');
        expect(labels).toEqual([
          'desktop.name', 'launcher.summary',
          ...(move ? ['launcher.install', move] : []),
          'launcher.accessibility', 'launcher.accessibility.detail',
          'launcher.screen', 'launcher.screen.detail', 'launcher.update', 'launcher.complete', 'launcher.restart',
        ].map(key => catalog[key]));
      }
    }
  });

  it('reads the launcher labels in each language and redirects downloads to the site', () => {
    const locales = resolve('src/locales');
    expect(run('catalog', locales, 'pt-BR')).toBe(JSON.parse(readFileSync(join(locales, 'pt.json'), 'utf8'))['launcher.code']);
    expect(run('catalog', locales, 'es-MX')).toBe('Usar en Arara Code');
    expect(run('catalog', locales, 'de-DE')).toBe('Use in Arara Code');
    expect(run('download')).toBe('https://arara.code.app.br');
  });
});
