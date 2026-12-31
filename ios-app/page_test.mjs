// node ios-app/page_test.mjs — the page's own script against a stand-in DOM and Supabase: whose readings
// it shows inside the iPhone app and in a browser, and what it says when they are low or old.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
const html = readFileSync(new URL('../web/index.html', import.meta.url), 'utf8');
const script = html.slice(html.lastIndexOf('<script>') + 8, html.lastIndexOf('</script>'));

async function open({ app, own = [], follows = [], lang = 'en', link = 'L'.repeat(64) }) {
  const els = {}, asked = [], widgets = [];
  const el = () => {
    const c = new Set(['hidden']);
    return { textContent: '', innerHTML: '', dataset: {}, style: {}, kids: [], setAttribute() {}, focus() {}, replaceChildren(...k) { this.kids = k; },
      classList: { contains: (x) => c.has(x), add: (x) => c.add(x), remove: (x) => c.delete(x), toggle: (x, on = !c.has(x)) => (on ? c.add(x) : c.delete(x)) } };
  };
  const store = { lang, session: JSON.stringify({ access_token: 'a', refresh_token: 'r', expires_at: Date.now() + 9e6, user: 'me' }) };
  const rows = (list) => list.map(([min, mg_dl, trend = 0]) => ({ ts: new Date(Date.now() - min * 60000).toISOString(), mg_dl, trend }));
  const answer = (p) => {
    if (p.includes('/readings?user_id=eq.me')) return p.includes('ts=gte') ? rows(own.filter(([m]) => m < 180)) : rows(own.slice(-1));
    if (p.includes('/readings?user_id=eq.mum')) return rows([[1, 120]]);
    if (p.includes('/feed_tokens')) return link ? [{ token: link }] : [];
    if (p.includes('/rpc/new_feed_token')) return 'N'.repeat(64);
    if (p.includes('/follows')) return follows.map((owner) => ({ owner }));
    if (p.includes('shared_alarms')) return follows.map((id) => ({ id, shared_alarms: [] }));
    if (p.includes('/profiles?id=eq.me')) return [{ display_name: 'Kai' }];
    if (p.includes('/profiles')) return follows.map((id) => ({ id, display_name: 'Mum' }));
    return [];
  };
  const window = { matchMedia: () => ({ matches: false }), addEventListener() {}, ...(app ? { Capacitor: { isNativePlatform: () => true, nativePromise: async (...a) => widgets.push(JSON.parse(JSON.stringify(a))) } } : {}) };
  vm.runInNewContext(script, {
    window, URL, URLSearchParams, Date, Math, JSON, console, setInterval() {}, history: {}, SUKOON: { url: 'https://db', key: 'k' },
    location: { search: '', href: app ? 'capacitor://localhost/' : 'https://x/sukoon/', pathname: '/' },
    navigator: { language: 'en', userAgent: 'iPhone', maxTouchPoints: 5 },
    localStorage: { getItem: (k) => store[k] ?? null, setItem: (k, v) => (store[k] = v), removeItem: (k) => delete store[k] },
    document: { getElementById: (id) => (els[id] ??= el()), querySelectorAll: () => [], createElement: el, addEventListener() {}, documentElement: {}, visibilityState: 'visible' },
    fetch: async (u) => { asked.push(u); return { ok: true, text: async () => JSON.stringify(answer(u)) }; },
  });
  await new Promise((r) => setTimeout(r, 30));
  const shown = (id) => !!els[id] && !els[id].classList.contains('hidden');
  return { say: (id) => els[id]?.textContent, shown, kids: () => els.people.kids.map((k) => k.textContent), asked, widgets, tap: (id) => els[id].onclick() };
}

let p = await open({ app: true, own: [[6, 110], [1, 112]] });
assert.equal(p.say('value'), 112); assert.equal(p.say('whoName'), 'Kai'); assert.match(p.say('footNote'), /Android stays the real alarm/); assert.ok(!p.shown('install'));
p = await open({ app: true, own: [[1, 50]] });
assert.equal(p.say('pill'), 'Very low'); assert.match(p.say('detail'), /15 g of fast carbs now/); assert.ok(!p.shown('onItGo'), 'no "I’m on it" about yourself');
p = await open({ app: true, own: [[1, 65]], lang: 'ar' });
assert.match(p.say('detail'), /كُل ١٥ جرام/);
p = await open({ app: true, own: [[12, 65]] });
assert.equal(p.say('value'), '–', 'a reading over 10 minutes old is never shown as current'); assert.match(p.say('detail'), /Last reading 65, 12 min ago/);
p = await open({ app: true, own: [[1, 112]], follows: ['mum'] });
assert.deepEqual(p.kids(), ['Kai', 'Mum']); assert.equal(p.say('value'), 112);
p = await open({ app: true, follows: ['mum'] }); // no sensor of your own: following only
assert.equal(p.say('whoName'), 'Mum'); assert.match(p.say('footNote'), /emergency contacts/);
p = await open({ app: true });
assert.ok(p.shown('code'));
p = await open({ app: false, own: [[1, 50]] }); // the public page is as it was
assert.ok(p.shown('code') && p.shown('install')); assert.ok(!p.asked.some((u) => u.includes('user_id=eq.me')));
assert.deepEqual(p.widgets, []);

// the widgets get the read link and the language, and nothing of the sign-in
p = await open({ app: true, own: [[1, 112]] });
const shared = { feed: 'https://db/functions/v1/nightscout', token: 'L'.repeat(64), lang: 'en' };
assert.deepEqual(p.widgets, [['SukoonWidget', 'share', shared]]); assert.ok(!p.asked.some((u) => u.includes('new_feed_token')), 'an existing link is kept');
p.tap('lang'); await new Promise((r) => setTimeout(r, 10));
assert.equal(p.widgets[1][2].lang, 'ar');
p = await open({ app: true, own: [[1, 112]], link: null }); // never made one on the Android
assert.equal(p.widgets[0][2].token, 'N'.repeat(64));
p = await open({ app: true, follows: ['mum'] }); // no readings of your own: nothing to share
assert.deepEqual(p.widgets, []);
console.log('iPhone app page: all checks pass');
