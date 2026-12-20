import { afterAll, beforeAll, describe, it, expect } from 'vitest';
import { mkdirSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile, spawnSync } from 'node:child_process';
import { promisify } from 'node:util';

describe.runIf(process.platform === 'darwin')('native window capture', () => {
  let directory;
  const compile = async (name, source) => {
    mkdirSync(join(directory, name));
    writeFileSync(join(directory, name, 'main.swift'), source);
    const binary = join(directory, name, name);
    await promisify(execFile)('xcrun', ['swiftc', '-target', `${process.arch === 'arm64' ? 'arm64' : 'x86_64'}-apple-macosx13.0`, resolve('native/macos/Capture.swift'), join(directory, name, 'main.swift'), '-o', binary], { encoding: 'utf8', timeout: 120000 });
    return binary;
  };
  beforeAll(() => { directory = mkdtempSync(join(tmpdir(), 'arara-capture-')); });
  afterAll(() => { if (directory) rmSync(directory, { recursive: true }); });
  it('asks the system for the final size, capped at 1280 pixels wide', async () => {
    const binary = await compile('size', 'import AppKit\nprecondition(captureSize(CGSize(width: 1440, height: 900), scale: 2, limit: 1280) == CGSize(width: 1280, height: 800))\nprecondition(captureSize(CGSize(width: 400, height: 300), scale: 2, limit: 1280) == CGSize(width: 800, height: 600))\nprecondition(captureSize(CGSize(width: 0, height: 0), scale: 1, limit: 1280) == CGSize(width: 1, height: 1))\n');
    const tested = spawnSync(binary, [], { encoding: 'utf8', timeout: 5000 });
    expect(tested.status, tested.stderr).toBe(0);
  }, 150000);
  it('captures a real window at the requested size through both paths when Screen Recording is allowed', async () => {
    const binary = await compile('window', 'import AppKit\nguard CGPreflightScreenCaptureAccess() else { print("SKIP"); exit(0) }\n_ = NSApplication.shared\nlet window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)\nwindow.backgroundColor = .systemRed\nwindow.orderFrontRegardless()\nRunLoop.main.run(until: Date().addingTimeInterval(0.8))\nlet number = CGWindowID(window.windowNumber)\nDispatchQueue.global().async {\n  let size = CGSize(width: 320, height: 240)\n  guard let modern = captureWindow(number, size: size), let cached = captureWindow(number, size: size), let legacy = captureWithWindowList(number, size: size) else { print("NOIMAGE"); exit(2) }\n  precondition(modern.width == 320 && modern.height == 240 && cached.width == 320 && legacy.width == 320)\n  print("OK"); exit(0)\n}\nRunLoop.main.run(until: Date().addingTimeInterval(8))\nexit(3)\n');
    const tested = spawnSync(binary, [], { encoding: 'utf8', timeout: 15000 });
    expect(tested.status, tested.stderr + tested.stdout).toBe(0);
    console.log(`capture: ${tested.stdout.trim()}`);
  }, 150000);
});
