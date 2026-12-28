import { describe, it, expect } from 'vitest';
import { validateRequest } from './protocol.js';
const base = { version: 1, action: 'input', frameId: 'f', windowId: 'w' };
describe('native input boundaries', () => {
  it.each([null, [], {}, { version: 2, action: 'status' }, { version: 1, action: 'status', command: 'x' }, { ...base, operation: 'click', x: -1, y: 1 }, { ...base, operation: 'keys', keys: ['W'], durationMs: 5001 }, { ...base, operation: 'keys', keys: ['password'] }, { ...base, operation: 'relative_move', dx: Infinity, dy: 0 }, { ...base, frameId: '', operation: 'click', x: 1, y: 2 }])('rejects %j', value => expect(() => validateRequest(value)).toThrow('invalid_request'));
  it.each([{ operation: 'click', x: 5, y: 10, durationMs: 3000 }, { operation: 'keys', keys: ['W', 'SHIFT'], durationMs: 5000 }, { operation: 'relative_move', dx: 20, dy: -10 }, { operation: 'text', value: 'hello' }])('supports bounded native input %j', input => expect(validateRequest({ ...base, ...input })).toEqual({ ...base, ...input }));
  it('accepts bounded pixel scroll and rejects empty, fractional and excessive deltas', () => {
    expect(validateRequest({ ...base, operation: 'scroll', dy: 600 })).toMatchObject({ operation: 'scroll', dy: 600 });
    expect(validateRequest({ ...base, operation: 'click', x: 1, y: 1, pace: 'fast' })).toMatchObject({ pace: 'fast' });
    expect(() => validateRequest({ ...base, operation: 'click', x: 1, y: 1, pace: 'slow' })).toThrow('invalid_request');
    for (const delta of [{}, { dy: 0 }, { dy: 1.5 }, { dx: 2001 }, { dy: Infinity }]) expect(() => validateRequest({ ...base, operation: 'scroll', ...delta })).toThrow('invalid_request');
  });
  it('validates batch steps against the same single-step boundaries', () => {
    const batch = { version: 1, action: 'batch', windowId: 'w' };
    const steps = [{ action: 'act', uid: 'u', operation: 'press' }, { action: 'wait', durationMs: 300 }, { action: 'input', frameId: 'f', operation: 'text', value: 'Jev' }];
    expect(validateRequest({ ...batch, steps })).toEqual({ ...batch, steps });
    for (const bad of [[], Array.from({ length: 21 }, () => ({ action: 'wait', durationMs: 1 })), [{ action: 'launch_app', application: 'x' }], [{ action: 'wait', durationMs: 2001 }], [{ action: 'wait', durationMs: 1, uid: 'u' }], [{ action: 'act', operation: 'press' }], [{ action: 'input', frameId: 'f', operation: 'keys', keys: ['W'], durationMs: 9000 }], [{ action: 'act', uid: 'u', operation: 'press', windowId: 'other' }], [{ action: 'act', uid: 'u', operation: 'press', steps: [] }]]) expect(() => validateRequest({ ...batch, steps: bad })).toThrow('invalid_request');
    expect(() => validateRequest({ version: 1, action: 'batch', steps })).toThrow('invalid_request');
    expect(() => validateRequest({ version: 1, action: 'status', steps })).toThrow('invalid_request');
  });
});
