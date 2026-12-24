// Every 30 s, at Chrome start and after an install or update: the pages follow the host (ON, OFF or gone),
// so the popup never has to be opened.
const HOST = 'http://127.0.0.1:8873';
async function check() {
  let want = false;
  try {
    const r = await fetch(HOST + '/status', { cache: 'no-store' });
    want = !!(await r.json()).on;
  } catch (e) {}
  const { on } = await chrome.storage.local.get('on');
  if (on !== want) await chrome.storage.local.set({ on: want });
}
chrome.alarms.create('check', { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(a => { if (a.name === 'check') return check(); });
chrome.runtime.onStartup.addListener(check);
chrome.runtime.onInstalled.addListener(check);
