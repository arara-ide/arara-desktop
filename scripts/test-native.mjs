import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { resolve } from 'node:path';
process.chdir(fileURLToPath(new URL('../', import.meta.url)));
const { version: appVersion } = JSON.parse(readFileSync('package.json', 'utf8'));
const binary = process.platform === 'darwin' ? resolve('dist/Arara Desktop.app/Contents/MacOS/arara-desktop') : resolve(`dist/arara-desktop${process.platform === 'win32' ? '.exe' : ''}`);
const child = spawn(binary, process.platform === 'darwin' ? ['--disclaim'] : [], { stdio: ['pipe', 'pipe', 'inherit'] });
const lines = createInterface({ input: child.stdout });
const pending = [];
lines.on('line', line => pending.shift()?.(JSON.parse(line)));
const call = request => new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(new Error('Native response timeout')), 12000);
  pending.push(reply => { clearTimeout(timer); assert.equal(reply.version, 1); resolve(reply); });
  child.stdin.write(`${JSON.stringify({ version: 1, ...request })}\n`);
});
try {
  const status = await call({ action: 'status' });
  assert.equal(status.result.appVersion, appVersion);
  assert.equal(status.result.platform, process.platform);
  assert.equal(status.result.audio, false);
  assert.equal(typeof status.result.accessibility, 'boolean');
  if (process.platform === 'darwin') assert.equal(status.result.responsible, 'self');
  if (process.platform === 'darwin' && status.result.defaultBrowser !== undefined) assert.match(status.result.defaultBrowser, /^[A-Za-z0-9.-]+$/);
  if (process.platform === 'darwin' && process.argv.includes('--spotlight')) {
    const application = process.env.ARARA_TEST_APPLICATION;
    assert.ok(application, 'Set ARARA_TEST_APPLICATION to a test app bundle identifier');
    assert.equal(status.result.input, true, 'Accessibility permission required');
    const launch = () => call({ action: 'launch_app', application });
    const first = await launch();
    assert.equal(first.result?.method, 'spotlight', JSON.stringify(first));
    assert.ok(first.result.windowId);
    const info = await call({ action: 'window_info', windowId: first.result.windowId });
    assert.equal(info.result?.application, application);
    assert.equal(info.result.active, true);
    assert.equal((await launch()).result?.method, 'active');
    console.log('PASS Spotlight switch, focused window and repeated activation');
  }
  if (status.result.sessionLocked === true) {
    assert.equal(status.result.input, false);
    assert.equal((await call({ action: 'focus_window', windowId: 'missing' })).error, 'session_locked');
    assert.equal((await call({ action: 'input', windowId: 'missing', frameId: 'missing', operation: 'click', x: 1, y: 1 })).error, 'session_locked');
  }
  assert.ok((await call({ action: 'unknown' })).error);
  assert.ok((await call({ action: 'input', windowId: 'missing', frameId: 'missing', operation: 'keys', keys: ['W'], durationMs: 99999 })).error);
  assert.equal((await call({ action: 'stop' })).result.stopped, true);
  console.log(`PASS native protocol, capabilities, malformed target rejection and stop (${process.platform})`);

} finally {
  child.stdin.end();
  await new Promise(resolve => { child.once('exit', resolve); setTimeout(() => { child.kill(); resolve(); }, 1500).unref(); });
  lines.close();
}
