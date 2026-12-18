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
for (x, y, limit) in [(0, 0, 0), (1, 0, 1), (-40, 40, 1), (120, -73, 3), (-2000, 1999, 12)] {
    for reduced in [true, false] {
        let deltas = desktopScrollDeltas(x, y, reducedMotion: reduced)
        precondition(deltas.count <= (reduced ? 1 : limit))
        precondition(deltas.allSatisfy { $0.0 != 0 || $0.1 != 0 })
        precondition(deltas.map { $0.0 }.reduce(0, +) == x)
        precondition(deltas.map { $0.1 }.reduce(0, +) == y)
    }
}
`, { flag: 'a' });
    binary = join(directory, 'keys');
    await promisify(execFile)('xcrun', ['swiftc', resolve('native/macos/InputKeys.swift'), main, '-o', binary], { encoding: 'utf8', timeout: 90000 });
  }, 100000);
  afterAll(() => { if (directory) rmSync(directory, { recursive: true }); });
  it('preserves chord modifiers and exact scroll distances with bounded steps', () => {
    const tested = spawnSync(binary, [], { encoding: 'utf8', timeout: 3000 });
    expect(tested.status, tested.stderr).toBe(0);
  });
});
