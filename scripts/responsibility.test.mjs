import { afterAll, beforeAll, describe, it, expect } from 'vitest';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile, spawnSync } from 'node:child_process';
import { promisify } from 'node:util';

const harness = `import Foundation
let arguments = CommandLine.arguments
if arguments.count > 2 && arguments[1] == "launch" {
    print(desktopLaunchArguments(Array(arguments.dropFirst(3)), responsible: arguments[2]).joined(separator: "|"))
    exit(0)
}
if arguments.count > 1 && arguments[1] == "forward" {
    print(desktopDisclaimedArguments(Array(arguments.dropFirst(2))).joined(separator: "|"))
    exit(0)
}
desktopDisclaim(arguments, executable: arguments[0])
if arguments.count > 1 && arguments[1] == "loop" {
    desktopDisclaim(desktopLaunchArguments(arguments), executable: arguments[0])
    print("\\(desktopResponsibility()) \\(arguments.dropFirst(2).joined(separator: " "))")
    exit(0)
}
if arguments.contains("echo") { print("\\(desktopResponsibility()) \\(readLine() ?? "")"); exit(0) }
print("\\(getpid()) \\(desktopResponsibility()) \\(arguments.dropFirst().joined(separator: " "))")
`;

describe.runIf(process.platform === 'darwin')('responsibility disclaim', () => {
  let directory;
  let binary;
  beforeAll(async () => {
    directory = mkdtempSync(join(tmpdir(), 'arara-responsibility-'));
    const main = join(directory, 'main.swift');
    writeFileSync(main, harness);
    binary = join(directory, 'responsibility');
    await promisify(execFile)('xcrun', ['swiftc', resolve('native/macos/Responsibility.swift'), main, '-o', binary], { encoding: 'utf8', timeout: 90000 });
  }, 100000);
  afterAll(() => { if (directory) rmSync(directory, { recursive: true }); });

  it('removes only the disclaim flag and keeps the executable first', () => {
    const forwarded = spawnSync(binary, ['forward', '/app/arara-desktop', '--disclaim', '--other', '--disclaim'], { encoding: 'utf8', timeout: 3000 });
    expect(forwarded.stdout.trim()).toBe('/app/arara-desktop|--other');
  });

  it('always detaches the permission window from the app that opened it', () => {
    const launch = (responsible, args) => spawnSync(binary, ['launch', responsible, ...args], { encoding: 'utf8', timeout: 3000 }).stdout.trim();
    expect(launch('host', ['/app', '--permissions'])).toBe('/app|--permissions|--disclaim');
    expect(launch('host', ['/app', '--permissions', '--disclaim'])).toBe('/app|--permissions|--disclaim');
    expect(launch('self', ['/app', '--permissions'])).toBe('/app|--permissions');
    expect(launch('unknown', ['/app', '--permissions'])).toBe('/app|--permissions');
    expect(launch('host', ['/app'])).toBe('/app');
  });

  it('runs the permission window exactly once after detaching, without re-executing in a loop', () => {
    const window = spawnSync(binary, ['loop', '--permissions'], { encoding: 'utf8', timeout: 3000 });
    expect(window.status, window.stderr).toBe(0);
    expect(window.stdout.trim()).toBe('self --permissions');
  });

  it('replaces the process with one responsible for its own permissions', () => {
    const child = spawnSync(binary, ['--disclaim', 'keep'], { encoding: 'utf8', timeout: 3000 });
    expect(child.status, child.stderr).toBe(0);
    const [pid, responsible, ...rest] = child.stdout.trim().split(' ');
    expect(Number(pid)).toBe(child.pid);
    expect(responsible).toBe('self');
    expect(rest).toEqual(['keep']);
  });

  it('keeps stdio across the replacement so the protocol pipe survives', () => {
    const child = spawnSync(binary, ['--disclaim', 'echo'], { encoding: 'utf8', timeout: 3000, input: '{"version":1}\n' });
    expect(child.status, child.stderr).toBe(0);
    expect(child.stdout.trim()).toBe('self {"version":1}');
  });
});
