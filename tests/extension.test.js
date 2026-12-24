// node --test tests/   (no dependencies). The classroom must get the processed voice by itself (F1, F6, F30).
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const read = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const CLASS = 'mpa.markobosko.org';

test('both content scripts run on the classroom address', () => {
  const m = JSON.parse(read('extension/manifest.json'));
  for (const js of ['bridge.js', 'inject.js'])
    assert.ok(m.content_scripts.some(c => c.js.includes(js) && c.matches.includes(`https://${CLASS}/*`)), js);
});

test('the host and the popup know the classroom address', () => {
  assert.ok(read('app/Http.swift').includes(`origin == "https://${CLASS}"`));
  assert.ok(read('extension/popup.js').includes(CLASS.replace(/\./g, '\\.')));
});

// background.js run for real, with a fake host and a fake chrome
async function background(event, host, stored) {
  const store = { on: stored }, on = {};
  const hook = name => ({ addListener: f => { on[name] = f; } });
  vm.runInNewContext(read('extension/background.js'), {
    fetch: async () => { if (host === 'gone') throw new Error('gone'); return { json: async () => ({ on: host === 'on' }) }; },
    chrome: {
      storage: { local: { get: async () => ({ ...store }), set: async o => Object.assign(store, o) } },
      alarms: { create() {}, onAlarm: hook('alarm') },
      runtime: { onStartup: hook('startup'), onInstalled: hook('installed') },
    },
  });
  assert.ok(on[event], `no listener for ${event}`);
  await on[event]({ name: 'check' });
  await new Promise(r => setTimeout(r, 10));
  return store.on;
}

for (const event of ['alarm', 'startup', 'installed']) {
  test(`${event}: host ON switches the extension on without the popup`, async () => {
    assert.strictEqual(await background(event, 'on', false), true);
  });
  test(`${event}: host OFF or gone switches it off`, async () => {
    assert.strictEqual(await background(event, 'off', true), false);
    assert.strictEqual(await background(event, 'gone', true), false);
  });
}

// popup.js run for real, with a fake host and a fake page: the elements are the ids popup.html really has
async function popup(status) {
  const ids = [...read('extension/popup.html').matchAll(/id="([^"]+)"/g)].map(m => m[1]);
  const els = Object.fromEntries(ids.map(i => [i, { textContent: '', style: {} }]));
  vm.runInNewContext(read('extension/popup.js'), {
    document: { getElementById: i => els[i] || null, createElement: () => ({ appendChild() {} }) },
    fetch: async () => { if (!status) throw new Error('gone'); return { json: async () => status }; },
    chrome: { storage: { local: { set() {} } }, tabs: { query() {} }, runtime: { getManifest: () => ({ version: '5' }) } },
    setInterval() {},
  });
  await new Promise(r => setTimeout(r, 10));
  return els;
}
const host = gain => ({ on: false, error: '', chain: [], levels: { in: -90, inRms: -90, out: -90, outRms: -90 }, gain });

test('the popup shows INPUT GAIN and OUTPUT GAIN from /status', async () => {
  const e = await popup(host({ input: -1, output: 5.5 }));
  assert.strictEqual(e.gi?.textContent, 'INPUT GAIN -1.0 dB');
  assert.strictEqual(e.go?.textContent, 'OUTPUT GAIN +5.5 dB');
});

test('host gone: the popup shows no old gain', async () => {
  const e = await popup(null);
  assert.strictEqual(e.gi?.textContent, 'INPUT GAIN -');
  assert.strictEqual(e.go?.textContent, 'OUTPUT GAIN -');
});

test('the popup shows its own version', async () => {
  assert.strictEqual((await popup(null)).ver?.textContent, 'v5');
});

test('version 5 everywhere', () => {
  assert.match(read('app/App.swift'), /^let VERSION = 5$/m);
  assert.strictEqual(JSON.parse(read('extension/manifest.json')).version, '5');
});

test('the workflow refuses to replace an existing release', () => {
  const y = read('.github/workflows/build.yml');
  assert.ok(!y.includes('--clobber') && !y.includes('gh release upload'));
  assert.match(y, /exit 1/);
});
