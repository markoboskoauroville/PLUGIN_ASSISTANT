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

test('version 4 everywhere', () => {
  assert.match(read('app/App.swift'), /^let VERSION = 4$/m);
  assert.strictEqual(JSON.parse(read('extension/manifest.json')).version, '4');
});

test('the workflow refuses to replace an existing release', () => {
  const y = read('.github/workflows/build.yml');
  assert.ok(!y.includes('--clobber') && !y.includes('gh release upload'));
  assert.match(y, /exit 1/);
});
