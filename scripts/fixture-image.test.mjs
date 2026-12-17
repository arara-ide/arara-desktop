import { expect, it } from 'vitest';
import { assertFixtureImage } from './fixture-image.mjs';

const jpeg = { mimeType: 'image/jpeg', data: '/9j/' };
const png = { mimeType: 'image/png', data: 'iVBORw0KGgo=' };

it.each([
  ['darwin', jpeg, png],
  ['win32', png, jpeg],
  ['linux', png, jpeg],
])('validates screenshot metadata and signature on %s', (platform, expected, other) => {
  assertFixtureImage(expected, platform);
  expect(() => assertFixtureImage(other, platform)).toThrow();
  expect(() => assertFixtureImage({ ...expected, data: other.data }, platform)).toThrow();
  expect(() => assertFixtureImage({ ...expected, mimeType: other.mimeType }, platform)).toThrow();
  expect(() => assertFixtureImage({ ...expected, data: expected.data.slice(0, 3) }, platform)).toThrow();
});
