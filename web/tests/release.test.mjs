// Run with: node --test tests/*.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { iosMajor, pickRelease } from '../site/js/release.js';

const agent = (system, rest) => `Mozilla/5.0 (iPhone; CPU iPhone OS ${system} like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) ${rest}`;

test('the page offers the iOS 26 build only to phones that can run it', () => {
  assert.equal(pickRelease(agent('16_7', 'Version/16.6 Mobile/15E148 Safari/604.1')), 'legacy');
  assert.equal(pickRelease(agent('18_5', 'Version/18.5 Mobile/15E148 Safari/604.1')), 'legacy');
  // iOS 26 and later keep 18_x in the system part; Version/ tells the truth.
  assert.equal(pickRelease(agent('18_6', 'Version/26.0 Mobile/15E148 Safari/604.1')), 'current');
  assert.equal(pickRelease(agent('18_7', 'Version/27.1 Mobile/15E148 Safari/604.1')), 'current');
});

test('other browsers: old versions are recognised, and the page asks when the phone does not say', () => {
  for (const browser of ['CriOS/140.0', 'FxiOS/143.0', 'EdgiOS/140.0 Version/18.0']) {
    const rest = `${browser} Mobile/15E148 Safari/604.1`;
    assert.equal(pickRelease(agent('17_4', rest)), 'legacy', browser);
    // iOS 18 and every later version report 18 here.
    assert.equal(iosMajor(agent('18_7', rest)), null, browser);
    assert.equal(pickRelease(agent('18_7', rest)), 'ask', browser);
    assert.equal(pickRelease(agent('26_1', rest)), 'current', browser);
  }
});

test('a computer gets the current release', () => {
  assert.equal(pickRelease('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/140 Safari/537.36'), 'current');
  assert.equal(pickRelease('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/26.0 Safari/605.1.15'), 'current');
});
