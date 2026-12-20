import { spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { isAbsolute } from 'node:path';
import { createInterface } from 'node:readline';

const [binary] = process.argv.slice(2);
if (!binary || !isAbsolute(binary)) throw new Error('invalid_helper_path');

const locale = (process.env.LC_ALL || process.env.LC_MESSAGES || process.env.LANG || '').slice(0, 2);
const language = ['pt', 'es'].includes(locale) ? locale : 'en';
const catalog = JSON.parse(readFileSync(new URL(`../src/locales/${language}.json`, import.meta.url), 'utf8'));
const { version } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
const tool = {
  name: 'move_cursor',
  description: catalog['mcp.move'],
  inputSchema: {
    type: 'object',
    required: ['application', 'x', 'y'],
    additionalProperties: false,
    properties: {
      application: { type: 'string', minLength: 1, maxLength: 200 },
      x: { type: 'integer', minimum: 0 },
      y: { type: 'integer', minimum: 0 },
    },
  },
};

function validTarget(args) {
  return args && Object.keys(args).length === 3 &&
    typeof args.application === 'string' && args.application.trim().length > 0 && args.application.length <= 200 &&
    [args.x, args.y].every(value => Number.isSafeInteger(value) && value >= 0);
}

async function moveCursor({ application, x, y }, signal) {
  const child = spawn(binary, process.platform === 'darwin' ? ['--disclaim'] : [], {
    stdio: ['pipe', 'pipe', 'inherit'],
  });
  const closed = new Promise(resolve => child.once('close', resolve));
  let terminate;
  const abort = () => {
    child.stdin.end();
    terminate ??= setTimeout(() => child.kill(), 1500);
  };
  const timeout = setTimeout(abort, 20_000);
  const lines = createInterface({ input: child.stdout, crlfDelay: Infinity });
  const replies = lines[Symbol.asyncIterator]();
  child.on('error', () => lines.close());
  child.stdin.on('error', () => lines.close());
  signal.addEventListener('abort', abort, { once: true });

  async function call(action, fields = {}) {
    if (child.stdin.writableEnded || signal.aborted) throw new Error('cancelled');
    child.stdin.write(JSON.stringify({ version: 1, action, ...fields }) + '\n');
    const { value } = await replies.next();
    if (child.stdin.writableEnded || signal.aborted) throw new Error('cancelled');
    const reply = JSON.parse(value ?? 'null');
    if (reply?.version !== 1) throw new Error('helper_unavailable');
    if (/^[a-z_]{1,50}$/.test(reply.error ?? '')) throw new Error(reply.error);
    if (!reply.result) throw new Error('invalid_helper_reply');
    return reply.result;
  }

  try {
    const status = await call('status');
    if (status.sessionLocked) throw new Error('session_locked');
    if (!status.input) throw new Error('input_unavailable');
    if (!status.screenshots) throw new Error('screen_permission');
    const { windows } = await call('list_windows');
    const targets = windows.filter(window => window.active && window.app === application && window.surface !== 'screen');
    if (targets.length !== 1) throw new Error('active_window_required');
    const { windowId } = targets[0];
    const { frameId, coordinateWidth, coordinateHeight } = await call('take_screenshot', { windowId });
    if (!frameId || !(x < coordinateWidth && y < coordinateHeight)) throw new Error('invalid_coordinates');
    const result = await call('input', { windowId, frameId, operation: 'move', x, y });
    if (result.performed !== 'move') throw new Error('invalid_helper_reply');
    return { performed: result.performed, verified: result.verified === true };
  } finally {
    clearTimeout(timeout);
    signal.removeEventListener('abort', abort);
    abort();
    lines.close();
    child.stdout.resume();
    await closed;
    clearTimeout(terminate);
  }
}

const input = createInterface({ input: process.stdin, crlfDelay: Infinity });
const versions = ['2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05'];
let active;
let ready = false;

function send(id, payload) {
  process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, ...payload }) + '\n');
}

async function handle(line) {
  let request;
  try {
    request = JSON.parse(line);
  } catch {
    return send(null, { error: { code: -32700, message: 'parse_error' } });
  }
  const { id, method, params } = request ?? {};
  if (request?.jsonrpc !== '2.0' || typeof method !== 'string') {
    return send(id ?? null, { error: { code: -32600, message: 'invalid_request' } });
  }
  if (id === undefined) {
    if (method === 'notifications/initialized') ready = true;
    if (method === 'notifications/cancelled' && active?.id === params?.requestId) active?.controller.abort();
    return;
  }
  if (method === 'initialize') {
    const protocolVersion = versions.includes(params?.protocolVersion) ? params.protocolVersion : versions[0];
    return send(id, { result: { protocolVersion, serverInfo: { name: 'arara-desktop', version }, capabilities: { tools: {} } } });
  }
  if (method === 'ping') return send(id, { result: {} });
  if (!ready) return send(id, { error: { code: -32002, message: 'not_initialized' } });
  if (method === 'tools/list') return send(id, { result: { tools: [tool] } });
  if (method !== 'tools/call') return send(id, { error: { code: -32601, message: 'method_not_found' } });
  if (params?.name !== tool.name || !validTarget(params.arguments)) {
    return send(id, { error: { code: -32602, message: 'invalid_params' } });
  }
  if (active) return send(id, { result: { isError: true, content: [{ type: 'text', text: 'busy' }] } });

  const controller = new AbortController();
  active = { id, controller };
  try {
    const result = await moveCursor(params.arguments, controller.signal);
    send(id, { result: { content: [{ type: 'text', text: JSON.stringify(result) }] } });
  } catch (error) {
    if (!controller.signal.aborted) {
      const code = /^[a-z_]{1,50}$/.test(error.message) ? error.message : 'helper_unavailable';
      send(id, { result: { isError: true, content: [{ type: 'text', text: code }] } });
    }
  } finally {
    active = undefined;
  }
}

input.on('line', line => { void handle(line); });
input.on('close', () => active?.controller.abort());
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => {
  input.close();
  process.stdin.unref();
});
