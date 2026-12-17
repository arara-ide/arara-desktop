import assert from 'node:assert/strict';

export function assertFixtureImage(image, platform) {
  const [mimeType, signature] = platform === 'darwin'
    ? ['image/jpeg', 'ffd8ff']
    : ['image/png', '89504e470d0a1a0a'];
  assert.equal(image.mimeType, mimeType);
  assert.equal(Buffer.from(image.data, 'base64').subarray(0, signature.length / 2).toString('hex'), signature);
}
