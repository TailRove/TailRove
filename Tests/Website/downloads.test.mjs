// Run from the repository root: node --test Tests/Website/downloads.test.mjs
// Synthetic events and a local fetch spy only. This fixture never contacts a server.
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync, readdirSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

const read = file => readFileSync(new URL('../../site/' + file, import.meta.url), 'utf8');
const code = read('downloads.js');
const home = read('index.html');
const privacy = read('privacy/index.html');
const origin = 'https://tailrove.com';
const version = home.match(/"softwareVersion": "([\d.]+)"/)[1];
const dmg = 'https://github.com/mriverodorta/TailRove/releases/download/v' + version +
  '/TailRove-' + version + '-arm64-notarized.dmg';

function store() {
  const values = new Map();
  return {
    getItem: key => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value),
    removeItem: key => values.delete(key),
    values
  };
}

function page(path = '/', options = {}) {
  const localStorage = options.local ?? store();
  const sessionStorage = options.session ?? store();
  const location = new URL(path, origin);
  const events = {};
  const requests = [];
  const button = {addEventListener(name, fn) { events.button = fn; }};
  const status = {};
  const document = {
    visibilityState: 'visible',
    getElementById(id) {
      return {'download-preference': button, 'download-status': status, 'download-statistics': {scrollIntoView() {}}}[id];
    }
  };
  const window = {addEventListener(name, fn) { events[name] = fn; }};
  window.top = options.frame ? {} : window;
  const navigator = {userAgent: 'Mozilla/5.0 Safari/605.1.15', userActivation: {isActive: true}};
  const fetch = (url, init) => {
    requests.push({url, ...init});
    return Promise.reject(new Error('Offline'));
  };
  const history = {replaceState(_state, _title, hash) {location.hash = hash;}};
  runInNewContext(code, {window, location, navigator, document, URLSearchParams, history,
    localStorage, sessionStorage, fetch: options.fetch ?? fetch});
  const click = (href = dmg, overrides = {}) => events.click?.({
    isTrusted: true, button: 0,
    target: {closest: () => href && {getAttribute: () => href}}, ...overrides
  });
  return {click, requests, events, status, button, localStorage, sessionStorage, location, window, navigator, document};
}

test('four direct download anchors stay in sync with the published version and settings', () => {
  const links = [...home.matchAll(/<a class="(?:nav-)?download" href="([^"]+)"/g)].map(match => match[1]);
  assert.deepEqual(links, Array(4).fill(dmg));
  const watched = readdirSync(new URL('../../site/watch/', import.meta.url), {withFileTypes:true})
    .filter(entry => entry.isDirectory()).map(entry => 'watch/' + entry.name + '/');
  for (const dir of ['', 'privacy/', 'support/', 'terms/', ...watched]) {
    const html = read(dir + 'index.html');
    assert.equal(html.split('<script src="/downloads.js" defer>').length, 2, dir);
    const qa = page('/' + dir + '?qa=1');
    const after = page('/', {session:qa.sessionStorage});
    after.click();
    assert.deepEqual(after.requests, [], dir);
  }
  assert.match(home, /href="\/privacy\/#download-statistics"/);
  for (const id of ['download-status','download-preference','exclude-downloads','download-statistics']) {
    assert.ok(privacy.includes('id="' + id + '"'));
  }
});

test('only the version leaves the page, with no credentials, referrer or retry', async () => {
  const p = page('/?source=example#install');
  assert.equal(p.requests.length, 0);
  p.click();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(p.requests, [{url:'https://counts.tailrove.com/v1/download', method:'POST',
    body:version, mode:'cors', credentials:'omit', referrerPolicy:'no-referrer', redirect:'error', keepalive:true}]);
  assert.equal(p.localStorage.values.size + p.sessionStorage.values.size, 0);
  assert.doesNotThrow(() => page('/', {fetch() { throw new Error('blocked'); }}).click());
});

test('no synthetic, cancelled, hidden, inactive or non-download clicks', () => {
  const p = page();
  for (const href of [null, dmg+'.sha256', dmg+'?test', dmg+'#fragment', dmg.replace('github.com','github.com.invalid'),
    dmg.replace('-notarized',''), dmg.replace('/v'+version+'/', '/v0.0.0/'), dmg.replace('https:', 'http:')]) p.click(href);
  for (const event of [{isTrusted:false},{defaultPrevented:true},{button:1},{button:2}]) p.click(dmg,event);
  p.document.visibilityState = 'hidden';
  p.click();
  p.document.visibilityState = 'visible';
  p.navigator.userActivation.isActive = false;
  p.click();
  delete p.navigator.userActivation;
  p.click();
  assert.deepEqual(p.requests, []);
});

test('automation, privacy signals, QA, frames and other hosts are excluded', () => {
  for (const env of [{webdriver:true},{globalPrivacyControl:true},{doNotTrack:'1'},{msDoNotTrack:'yes'},
    ...['','Chrome-Lighthouse','Googlebot','HeadlessChrome','Playwright','TestCrawler'].map(userAgent => ({userAgent}))]) {
    const p = page();
    Object.assign(p.navigator, env);
    p.click();
    assert.deepEqual(p.requests, []);
  }
  const legacy = page();
  legacy.window.doNotTrack = '1';
  for (const p of [legacy, page('/',{frame:true}),page('http://tailrove.com/'),page('https://www.tailrove.com/'),
    page('http://localhost/'),page('https://tailrove.com.invalid/'),page('/watch/product-tour/')]) {
    p.click();
    assert.deepEqual(p.requests, []);
  }
  const qa = page('/?qa=1');
  qa.click();
  const after = page('/', {session:qa.sessionStorage});
  after.click();
  assert.deepEqual([...qa.requests,...after.requests], []);
  assert.equal(qa.localStorage.values.size,0);
});

test('one-click exclusion, reload, open tabs, clear and same-page fragment', () => {
  const local = store();
  const homeTab = page('/', {local});
  const settings = page('/privacy/#exclude-downloads', {local});
  assert.match(settings.status.textContent, /browser is excluded/);
  assert.equal(settings.location.hash, '#download-statistics');
  assert.deepEqual([...local.values.values()], ['1']);
  homeTab.click();
  const reopened = page('/', {local});
  reopened.click();
  assert.deepEqual([...homeTab.requests, ...reopened.requests], []);
  settings.events.button();
  assert.equal(local.values.size,0);
  homeTab.click();
  assert.equal(homeTab.requests.length,1);
  settings.events.button();
  assert.equal(local.values.size,1);
  settings.events.button();
  settings.location.hash = '#exclude-downloads';
  settings.events.hashchange();
  assert.match(settings.status.textContent, /browser is excluded/);
});

test('storage failures and unknown flags never count or falsely confirm an exclusion', () => {
  const fail = () => { throw new Error('storage denied'); };
  for (const key of ['local','session']) {
    for (const broken of [{getItem:fail},{setItem:fail},{removeItem:fail},{setItem() {}},{getItem:()=> 'invalid'}]) {
      const p = page('/', {[key]:{...store(),...broken}});
      p.click();
      assert.deepEqual(p.requests, []);
    }
  }
  const session = store();
  const failed = page('/privacy/#exclude-downloads', {local:{...store(),setItem:fail},session});
  assert.match(failed.status.textContent, /Could not save/);
  const homeTab = page('/', {session});
  homeTab.click();
  assert.deepEqual(homeTab.requests, []);
});
