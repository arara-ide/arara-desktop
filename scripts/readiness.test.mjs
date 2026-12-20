import { expect, it } from 'vitest';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync, copyFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';

function isolated(run) {
  const dir = mkdtempSync(join(tmpdir(), 'arara-ready-'));
  try { run(dir); } finally { rmSync(dir, { recursive: true, force: true }); }
}

it.runIf(process.platform !== 'win32')('distinguishes unavailable, busy and actionable AT-SPI states', () => isolated(dir => {
  const binary = join(dir, 'ready');
  execFileSync('cc', ['-std=c11', '-Wall', '-Werror', '-Inative/linux', '-x', 'c', '-', '-o', binary], { input: `
#include "readiness.h"
#include <assert.h>
int main(void) {
  assert(control_state(1, 0, 1, 1) == -1);
  assert(control_state(0, 1, 1, 1) == 0);
  assert(control_state(0, 0, 0, 0) == 0);
  assert(control_state(0, 0, 1, 0) == 1);
  assert(control_state(0, 0, 0, 1) == 1);
}
` });
  expect(spawnSync(binary).status).toBe(0);
}));

it.runIf(process.platform === 'win32' || process.env.ARARA_TEST_DOTNET)('bounds Windows retries and rejects changed and protected controls', () => isolated(dir => {
  copyFileSync('native/windows/ControlState.cs', join(dir, 'ControlState.cs'));
  writeFileSync(join(dir, 'Ready.csproj'), '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net10.0</TargetFramework><Nullable>enable</Nullable></PropertyGroup></Project>');
  writeFileSync(join(dir, 'Program.cs'), `
if (ControlState.Check(true, true, true, true, 0) != "secure") return 1;
if (ControlState.Check(false, false, true, true, 0) != "stale") return 2;
if (ControlState.Check(false, true, false, true, 799) != "wait") return 3;
if (ControlState.Check(false, true, false, true, 800) != "stale") return 4;
if (ControlState.Check(false, true, true, true, 1) != null) return 5;
if (ControlState.Check(false, true, false, false, 0) != null) return 6;
return 0;
`);
  execFileSync(process.env.ARARA_TEST_DOTNET || 'dotnet', ['run', '-p:NuGetAudit=false', '-p:RestoreSources=' + dir], { cwd: dir, timeout: 60000 });
}), 65000);
