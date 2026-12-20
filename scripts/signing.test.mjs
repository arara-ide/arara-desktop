import { it, expect } from 'vitest';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { desktopSigning } from './signing.mjs';

it('pins local signing across builds and isolates CI and explicit identities', () => {
  const home = mkdtempSync(join(tmpdir(), 'desktop-signing-'));
  try {
    const dir = join(home, 'Library/Application Support/Arara Desktop');
    mkdirSync(dir, { recursive: true });
    expect(desktopSigning({}, home)[1]).toBe('-');
    const pin = join(dir, 'signing.sha1');
    writeFileSync(pin, 'a'.repeat(40));
    expect(desktopSigning({}, home)[1]).toBe('a'.repeat(40));
    expect(desktopSigning({ CI: '1' }, home)[1]).toBe('-');
    expect(desktopSigning({ ARARA_MACOS_SIGN_IDENTITY: 'release', ARARA_MACOS_SIGN_KEYCHAIN: 'isolated' }, home)).toEqual(['--sign', 'release', '--keychain', 'isolated', '--timestamp=none']);
    expect(desktopSigning({ ARARA_DESKTOP_SIGN_IDENTITY: 'custom', ARARA_MACOS_SIGN_IDENTITY: 'release', ARARA_MACOS_SIGN_KEYCHAIN: 'isolated' }, home)[1]).toBe('custom');
    writeFileSync(pin, '');
    expect(() => desktopSigning({}, home)).toThrow(/Invalid/);
  } finally { rmSync(home, { recursive: true }); }
});
