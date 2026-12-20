import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

export function desktopSigning(env = process.env, home = homedir()) {
  const configured = env.ARARA_DESKTOP_SIGN_IDENTITY || env.ARARA_MACOS_SIGN_IDENTITY;
  let identity = configured;
  if (!identity && !env.CI) {
    try {
      identity = readFileSync(join(home, 'Library/Application Support/Arara Desktop/signing.sha1'), 'utf8').trim();
      if (!/^[a-f0-9]{40}$/i.test(identity)) throw new Error('Invalid local Arara Desktop signing identity');
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
  }
  let keychain = env.ARARA_DESKTOP_SIGN_KEYCHAIN || (configured && !env.ARARA_DESKTOP_SIGN_IDENTITY && env.ARARA_MACOS_SIGN_KEYCHAIN);
  if (!configured && identity && !keychain) {
    const local = join(home, 'Library/Keychains/arara-desktop-local.keychain-db');
    if (existsSync(local)) {
      unlockSigningKeychain(identity, local, home);
      keychain = local;
    }
  }
  return ['--sign', identity || '-', ...(keychain ? ['--keychain', keychain] : []), '--timestamp=none'];
}

function unlockSigningKeychain(identity, keychain, home) {
  const lookup = spawnSync('/usr/bin/security', ['find-generic-password', '-a', identity, '-s', 'br.app.code.arara.desktop.local-signing', '-w', join(home, 'Library/Keychains/login.keychain-db')]);
  if (lookup.status !== 0 || !/^[0-9a-f]{64}\n?$/.test(lookup.stdout.toString()) || /["\r\n]/.test(keychain)) throw new Error('Arara Desktop signing keychain is unavailable');
  const input = Buffer.from(`unlock-keychain -p ${lookup.stdout.toString().trim()} "${keychain}"\n`);
  lookup.stdout.fill(0);
  const result = spawnSync('/usr/bin/security', ['-i'], { input, stdio: ['pipe', 'ignore', 'ignore'] });
  input.fill(0);
  if (result.status !== 0) throw new Error('Could not unlock the Arara Desktop signing keychain');
}
