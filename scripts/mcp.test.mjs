import { spawn } from 'node:child_process';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { expect, test } from 'vitest';

async function connect(binary, run) {
  const script = fileURLToPath(new URL('mcp.mjs', import.meta.url));
  const child = spawn(process.execPath, [script, binary], { stdio: ['pipe', 'pipe', 'inherit'] });
  const closed = new Promise(resolve => child.once('close', resolve));
  const lines = createInterface({ input: child.stdout });
  const replies = lines[Symbol.asyncIterator]();
  const send = message => child.stdin.write(JSON.stringify({ jsonrpc: '2.0', ...message }) + '\n');
  let id = 0;
  async function request(method, params) {
    send({ id: ++id, method, params });
    const reply = JSON.parse((await replies.next()).value);
    expect(reply).toMatchObject({ jsonrpc: '2.0', id });
    return reply;
  }
  try {
    expect((await request('initialize', { protocolVersion: '2025-06-18' })).result.protocolVersion).toBe('2025-06-18');
    send({ method: 'notifications/initialized' });
    expect((await request('tools/list')).result.tools.map(tool => tool.name)).toEqual(['move_cursor']);
    await run(request);
  } finally {
    child.stdin.end();
    lines.close();
    await closed;
  }
}

test.skipIf(process.platform === 'win32')('MCP positions only the named active window using a fresh native frame', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'arara-mcp-'));
  const binary = join(directory, 'helper');
  try {
    await writeFile(binary, `#!/usr/bin/env node
const { createInterface } = require('node:readline');
let stage = 0;
createInterface({ input: process.stdin }).on('line', line => {
  const request = JSON.parse(line);
  const results = {
    status: { input: true, screenshots: true },
    list_windows: { windows: [{ active: true, app: 'Fixture', windowId: 'w' }] },
    take_screenshot: { frameId: 'f', coordinateWidth: 20, coordinateHeight: 30, images: ['private'] },
    input: { performed: 'move', verified: false },
  };
  const correctTarget = stage < 2 || request.windowId === 'w';
  const correctMove = stage !== 3 || (request.frameId === 'f' && request.operation === 'move' && request.x === 12 && request.y === 24);
  if (Object.keys(results)[stage++] !== request.action || request.version !== 1 || !correctTarget || !correctMove) process.exit(1);
  console.log(JSON.stringify({ version: 1, result: results[request.action] }));
});
`, { mode: 0o700 });
    await connect(binary, async request => {
      const call = args => request('tools/call', { name: 'move_cursor', arguments: args });
      expect((await call({ application: 'Fixture', x: -1, y: 24 })).error.code).toBe(-32602);
      expect((await call({ application: 'Fixture', x: 12, y: 24, operation: 'click' })).error.code).toBe(-32602);
      expect((await call({ application: 'Other', x: 12, y: 24 })).result).toEqual({
        isError: true, content: [{ type: 'text', text: 'active_window_required' }],
      });
      expect((await call({ application: 'Fixture', x: 20, y: 24 })).result.content[0].text).toBe('invalid_coordinates');
      expect((await call({ application: 'Fixture', x: 12, y: 24 })).result.content).toEqual([
        { type: 'text', text: '{"performed":"move","verified":false}' },
      ]);
    });
  } finally {
    await rm(directory, { recursive: true });
  }
});

test.skipIf(!process.env.ARARA_MCP_TEST_HELPER)('MCP connects to the native helper and rejects a missing target', async () => {
  await connect(process.env.ARARA_MCP_TEST_HELPER, async request => {
    const response = await request('tools/call', {
      name: 'move_cursor', arguments: { application: 'arara-mcp-nonexistent-test-target', x: 0, y: 0 },
    });
    expect(response.result.isError).toBe(true);
    expect(['active_window_required', 'input_unavailable', 'screen_permission', 'session_locked']).toContain(response.result.content[0].text);
  });
});
