// Run: npm run test:footer
// Real extension methods, with SPFx placeholder/HTTP boundaries simulated locally.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require('typescript');
const { JSDOM } = require('jsdom');
const footerData = {};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname,
  '../src/extensions/pulseFooter/components/footerData.ts'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2019 }
}).outputText, { exports: footerData, URL, Error });
const code = ts.transpileModule(fs.readFileSync(path.join(__dirname,
  '../src/extensions/pulseFooter/PulseFooterApplicationCustomizer.ts'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2019 }
}).outputText;
const footerPlacement = {};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname,
  '../src/extensions/pulseFooter/footerPlacement.ts'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2019 }
}).outputText, { exports: footerPlacement });
const xml = fs.readFileSync(path.join(__dirname, '../sharepoint/assets/AppExtension.Footer.xml'), 'utf8');
const properties = JSON.parse(xml.match(/ClientSideComponentProperties="([^"]+)"/)[1].replace(/&quot;/g, '"'));
const data = { sections: [{ id: 'sites', title: 'Our sites', links: [{ id: 'home', text: 'Pulse', url: '/sites/pulse-FH' }] }] };
const plain = value => JSON.parse(JSON.stringify(value));
const flush = () => new Promise(resolve => setImmediate(resolve));
const response = (json, status = 200) => ({ ok: status >= 200 && status < 300, status, json: async () => json });

function setup(t, options = {}) {
  const dom = new JSDOM('<main style="overflow-y:auto">' +
    (options.available === false ? '' : '<div id="spPageCanvasContent">Page</div>') +
    '<footer><div data-automationid="SimpleFooter"><span>Native</span></div></footer></main>' +
    '<div id="bottom"><div id="other">Other extension</div></div>', {
    pretendToBeVisual: true,
    url: options.url || 'https://example.sharepoint.com/sites/sample-f3d4341e/SitePages/Home.aspx'
  });
  const doc = dom.window.document;
  let creations = 0, unmounts = 0;
  const hosts = new Set();
  const renders = [], errors = [], requests = [], handlers = new Map(), navigationHandlers = new Map();
  const provider = {
    changedEvent: {
      add(owner, handler) { handlers.set(owner, handler); },
      remove(owner, handler) { if (handlers.get(owner) === handler) handlers.delete(owner); }
    },
    tryCreateContent() { assert.fail('The upgrade must never create a docked placeholder'); }
  };
  const exports = {};
  vm.runInNewContext(code, {
    exports, document: doc, window: dom.window, URL, Error,
    Element: dom.window.Element, MutationObserver: dom.window.MutationObserver,
    require(name) {
      if (name === '@microsoft/sp-application-base') return {
        BaseApplicationCustomizer: class { onDispose() {} }, PlaceholderName: { Bottom: 2 }
      };
      if (name === '@microsoft/sp-core-library') return { Log: { info() {}, error: (_name, error) => errors.push(error) } };
      if (name === '@microsoft/sp-http') return { SPHttpClient: { configurations: { v1: {} } } };
      if (name === '@microsoft/sp-page-context') {
        class SPPermission {
          static editListItems = { Low: 4 };
          constructor(permissions) { this.permissions = permissions; }
          hasPermission(permission) { return (this.permissions.Low & permission.Low) === permission.Low; }
        }
        return { SPPermission };
      }
      if (name === 'react') return { createElement: (type, props) => ({ type, props }) };
      if (name === 'react-dom') return {
        render(element, host) {
          if (!hosts.has(host)) { creations++; hosts.add(host); }
          renders.push(element.props);
          host.innerHTML = '<div data-app-footer-root>Footer</div>';
        },
        unmountComponentAtNode() { unmounts++; }
      };
      if (name === './components/AppFooter') return { AppFooter() {} };
      if (name === './components/footerData') return footerData;
      if (name === './footerPlacement') return footerPlacement;
      if (name === 'PulseFooterApplicationCustomizerStrings') return { Title: 'Footer' };
      throw new Error('Unexpected dependency: ' + name);
    }
  });
  const extension = new exports.default();
  extension.properties = { ...properties, ...options.properties };
  extension.context = {
    placeholderProvider: provider,
    application: { navigatedEvent: {
      add(owner, handler) { navigationHandlers.set(owner, handler); },
      remove(owner, handler) { if (navigationHandlers.get(owner) === handler) navigationHandlers.delete(owner); }
    } },
    pageContext: {
      web: { absoluteUrl: 'https://example.sharepoint.com/sites/sample-f3d4341e' },
      list: { serverRelativeUrl: '/sites/consuming-site/SitePages' },
      listItem: { id: 1 },
      ...options.pageContext
    },
    spHttpClient: {
      async get(url) {
        requests.push({ method: 'GET', url });
        if (options.get) return options.get(url);
        return url.includes('EffectiveBasePermissions')
          ? response({ EffectiveBasePermissions: { High: 0, Low: options.editor ? 4 : 0 } }) : response(data);
      },
      async fetch(url, _config, settings) {
        requests.push({ url, ...settings });
        return options.fetch ? options.fetch(url, settings) : response({});
      }
    }
  };
  t.after(() => { extension.onDispose(); dom.window.close(); });
  return {
    extension, doc, renders, errors, requests,
    stats: () => ({ creations, unmounts, listeners: handlers.size, navigationListeners: navigationHandlers.size }),
    navigate(url, pageContext = {}) {
      dom.window.history.pushState({}, '', url);
      Object.assign(extension.context.pageContext, pageContext);
      for (const [owner, handler] of navigationHandlers) handler.call(owner);
    },
    change() { for (const [owner, handler] of handlers) handler.call(owner); },
    addCanvas() {
      const canvas = doc.createElement('div');
      canvas.id = 'spPageCanvasContent';
      doc.querySelector('main').prepend(canvas);
      return canvas;
    },
    async start() { await extension.onInit(); await flush(); }
  };
}

test('production URLs remain centralized when consumed by another site', t => {
  const { extension } = setup(t);
  assert.equal(extension.getFooterAssetUrl(properties.dataJsonUrl, ''),
    'https://example.sharepoint.com/sites/sample-6a32ecd0/code/footer.json');
  assert.equal(extension.getFooterAssetUrl(properties.logoImageUrl, ''),
    'https://example.sharepoint.com/sites/sample-6a32ecd0/SiteAssets/PulseLogos/Pulse-footer-logo.png');
});

test('Site Contents and list/library screens never mount the footer', async t => {
  for (const path of ['/_layouts/15/viewlsts.aspx', '/Shared%20Documents/Forms/AllItems.aspx',
    '/Lists/Requests/AllItems.aspx', '/SitePages/Forms/AllItems.aspx', '/_layouts/15/settings.aspx']) {
    const h = setup(t, { url: 'https://example.sharepoint.com/sites/sample-f3d4341e' + path });
    await h.start();
    assert.equal(h.stats().creations, 0, path);
    assert.equal(h.requests.length, 0, 'No footer data request on an excluded screen');
  }
});

test('SPA navigation to Site Contents disposes the footer, and returning creates exactly one', async t => {
  const h = setup(t);
  await h.start();
  h.navigate('/sites/consuming-site/_layouts/15/viewlsts.aspx');
  assert.equal(h.doc.querySelector('[data-app-footer]'), null);
  h.navigate('/sites/consuming-site/SitePages/News.aspx', { listItem: { id: 2 } });
  assert.equal(h.doc.querySelectorAll('[data-app-footer]').length, 1);
  assert.equal(h.stats().creations, 2);
});

test('mounts in the page without a native footer and preserves other Bottom content', async t => {
  const h = setup(t);
  h.doc.querySelector('footer').remove();
  await h.start();
  const host = h.doc.querySelector('[data-app-footer]');
  assert.equal(host.parentElement, h.doc.querySelector('main'));
  assert.equal(host.dataset.pulseFooterPlacement, 'canvas');
  assert.equal(host.style.width, '100%');
  assert.equal(host.style.minWidth, '0');
  assert.equal(h.doc.getElementById('other').style.display, '');
  assert.deepEqual(plain(h.renders.at(-1).data), data);
});

test('uses the native footer when in flow and removes its scoped stylesheet on disposal', async t => {
  const h = setup(t);
  const before = h.doc.querySelector('footer').outerHTML;
  await h.start();
  assert.equal(h.doc.querySelector('[data-app-footer]').dataset.pulseFooterPlacement, 'native');
  assert.match(h.doc.querySelector('style[data-pulse-footer-native-styles]').textContent, /:has/);
  assert.equal(h.doc.querySelector('footer span').getAttribute('style'), null);
  h.extension.onDispose();
  assert.equal(h.doc.querySelector('footer').outerHTML, before);
  assert.equal(h.doc.querySelector('style[data-pulse-footer-native-styles]'), null);
});

test('a late canvas mounts without a placeholder and receives data and editor permissions', async t => {
  const h = setup(t, { available: false, editor: true });
  await h.start();
  assert.equal(h.doc.querySelector('[data-app-footer]'), null);
  assert.equal(h.requests.length, 0);
  h.addCanvas();
  await new Promise(resolve => setTimeout(resolve, 40));
  assert.equal(h.stats().creations, 1);
  assert.deepEqual(plain(h.renders.at(-1).data), data);
  assert.equal(h.renders.at(-1).canEdit, true);
});

test('repeated placeholder events preserve the host and React state', async t => {
  const h = setup(t);
  await h.start();
  const host = h.extension.containerEl, count = h.renders.length;
  host.dataset.draft = 'unsaved';
  h.change(true);
  h.change(true);
  assert.equal(h.extension.containerEl, host);
  assert.equal(host.dataset.draft, 'unsaved');
  assert.equal(h.renders.length, count);
  assert.equal(h.stats().creations, 1);
});

test('native footer replacement moves the same React host without recreating its state', async t => {
  const h = setup(t);
  await h.start();
  const host = h.extension.containerEl;
  h.doc.querySelector('footer').remove();
  h.change();
  assert.equal(host.parentElement, h.doc.querySelector('main'));
  assert.equal(host.dataset.pulseFooterPlacement, 'canvas');
  assert.equal(h.extension.containerEl, host);
  assert.equal(h.stats().creations, 1);
  assert.equal(h.stats().unmounts, 0);
  assert.equal(h.doc.querySelectorAll('[data-app-footer]').length, 1);
});

test('a pinned native footer is not duplicated; comments added late precede the fallback', async t => {
  const h = setup(t);
  h.doc.querySelector('footer').style.position = 'fixed';
  await h.start();
  assert.equal(h.stats().creations, 0);
  h.doc.querySelector('footer').hidden = true;
  h.change();
  const host = h.extension.containerEl;
  assert.equal(host.dataset.pulseFooterPlacement, 'canvas');
  const comments = h.doc.createElement('section');
  h.doc.querySelector('main').append(comments);
  h.change();
  assert.equal(comments.nextElementSibling, host);
  assert.equal(h.doc.querySelector('style[data-pulse-footer-native-styles]'), null);
});

test('ambiguous or unsafe layouts never get a pinned or overlapping fallback', async t => {
  const duplicate = setup(t);
  duplicate.addCanvas();
  await duplicate.start();
  assert.equal(duplicate.stats().creations, 0);
  const offscreen = setup(t);
  offscreen.doc.getElementById('spPageCanvasContent').hidden = true;
  await offscreen.start();
  assert.equal(offscreen.stats().creations, 0);
  const other = setup(t);
  other.doc.getElementById('spPageCanvasContent').style.position = 'sticky';
  await other.start();
  assert.equal(other.stats().creations, 0);
  const clipped = setup(t);
  const canvas = clipped.doc.getElementById('spPageCanvasContent');
  canvas.style.overflowY = 'hidden';
  canvas.style.maxHeight = '100px';
  await clipped.start();
  assert.equal(clipped.stats().creations, 0);
});

test('opening navigation over the page does not unmount the footer or reset its draft', async t => {
  const h = setup(t);
  await h.start();
  const host = h.extension.containerEl;
  host.dataset.draft = 'unsaved';
  h.doc.querySelector('main').setAttribute('aria-hidden', 'true');
  h.change();
  assert.equal(h.extension.containerEl, host);
  assert.equal(host.dataset.draft, 'unsaved');
  assert.equal(h.stats().unmounts, 0);
});

test('document-scroll fallback is inserted inside main, never into body or the Bottom host', async t => {
  const h = setup(t);
  h.doc.querySelector('main').style.overflowY = 'visible';
  h.doc.querySelector('footer').remove();
  await h.start();
  assert.equal(h.extension.containerEl.parentElement, h.doc.querySelector('main'));
  assert.equal(h.extension.containerEl.dataset.pulseFooterPlacement, 'canvas');
});

test('extension disposal removes only its host and event subscription', async t => {
  const h = setup(t);
  await h.start();
  h.extension.onDispose();
  assert.equal(h.stats().listeners, 0);
  assert.equal(h.stats().navigationListeners, 0);
  assert.equal(h.stats().unmounts, 1);
  assert.ok(h.doc.getElementById('other'));
  h.change(true);
  assert.equal(h.stats().creations, 1);
});

test('requests completing after disposal cannot render an orphan footer', async t => {
  let finish;
  const h = setup(t, { get: url => url.includes('EffectiveBasePermissions') ? response({}) :
    new Promise(resolve => { finish = resolve; }) });
  await h.extension.onInit();
  const count = h.renders.length;
  h.extension.onDispose();
  finish(response(data));
  await flush();
  assert.equal(h.renders.length, count);
});

test('readers retain links; only file editors receive edit controls', async t => {
  const reader = setup(t), editor = setup(t, { editor: true });
  await reader.start();
  await editor.start();
  assert.equal(reader.renders.at(-1).canEdit, false);
  assert.equal(editor.renders.at(-1).canEdit, true);
});

test('readable links render before a pending edit-permission check, and remain visible on denial', async t => {
  let finishPermission;
  const h = setup(t, { get: url => url.includes('EffectiveBasePermissions') ?
    new Promise(resolve => { finishPermission = resolve; }) : response(data) });
  await h.start();
  assert.deepEqual(plain(h.renders.at(-1).data), data);
  assert.equal(h.renders.at(-1).canEdit, false);
  finishPermission(response({}, 403));
  await flush();
  assert.deepEqual(plain(h.renders.at(-1).data), data);
  assert.equal(h.renders.at(-1).loadError, '');
  assert.equal(h.renders.at(-1).canEdit, false);
  assert.equal(h.requests.filter(request => request.method !== 'GET').length, 0);
});

test('a denied JSON read displays an access-specific error and disables editing', async t => {
  const h = setup(t, { get: async url => url.includes('EffectiveBasePermissions') ?
    response({ EffectiveBasePermissions: { High: 0, Low: 4 } }) : response({}, 403) });
  await h.start();
  assert.match(h.renders.at(-1).loadError, /not available to this account/);
  assert.equal(h.renders.at(-1).data, undefined);
  assert.equal(h.renders.at(-1).canEdit, false);
});

test('save keeps the central PUT, concurrency header and displayed saved content', async t => {
  const h = setup(t, { editor: true });
  await h.start();
  const next = { sections: [{ id: 'updated', title: 'Updated', links: [] }] };
  await h.renders.at(-1).onSave(next);
  const saved = h.requests.find(request => request.method === 'PUT');
  assert.ok(saved.url.startsWith('https://example.sharepoint.com/sites/sample-6a32ecd0/_api/'));
  assert.equal(saved.headers['IF-MATCH'], '*');
  assert.deepEqual(JSON.parse(saved.body), next);
  assert.deepEqual(plain(h.renders.at(-1).data), next);
});

test('save preserves create-file fallback and propagates failures to the editor', async t => {
  const h = setup(t, { editor: true, fetch: async (_url, settings) => response({}, settings.method === 'PUT' ? 404 : 200) });
  await h.start();
  await h.renders.at(-1).onSave(data);
  assert.equal(h.requests.filter(request => request.method === 'POST').length, 1);
  assert.match(h.requests.find(request => request.method === 'POST').url, /overwrite=false/);
  const failing = setup(t, { editor: true, fetch: async () => response({}, 403) });
  await failing.start();
  await assert.rejects(failing.renders.at(-1).onSave(data), /Save failed 403/);
});

test('site-root welcome pages, nested pages and case-insensitive paths are included', async t => {
  for (const path of ['', '/', '/SitePages/Folder/News.aspx', '/SITEPAGES/Home.aspx']) {
    const h = setup(t, { url: 'https://example.sharepoint.com/sites/sample-f3d4341e' + path });
    await h.start();
    assert.equal(h.stats().creations, 1, path);
  }
});

test('missing page item, authoring, dialogs, and invalid/foreign routes fail closed', async t => {
  for (const options of [
    { pageContext: { listItem: undefined } },
    { pageContext: { list: undefined } },
    { url: 'https://example.sharepoint.com/sites/sample-f3d4341e/SitePages/Home.aspx' },
    { url: 'https://example.sharepoint.com/sites/sample-f3d4341e/SitePages/Home.aspx' },
    { url: 'https://example.sharepoint.com/sites/sample-f3d4341e/SitePages/Forms/DispForm.aspx' },
    { url: 'https://example.sharepoint.com/sites/sample-f3d4341e/SitePagesSibling/Home.aspx' },
    { url: 'https://example.sharepoint.com/sites/sample-f3d4341e/SitePages/Home.aspx' },
    { url: 'https://example.sharepoint.com/sites/sample-f3d4341e/SitePages/%xx.aspx' }
  ]) {
    const h = setup(t, options);
    await h.start();
    assert.equal(h.stats().creations, 0, JSON.stringify(options));
  }
});

test('starting on Site Contents and then navigating to a page loads data only once', async t => {
  const h = setup(t, { url: 'https://example.sharepoint.com/sites/sample-f3d4341e/_layouts/15/viewlsts.aspx' });
  await h.start();
  assert.equal(h.requests.length, 0);
  h.navigate('/sites/consuming-site/SitePages/Home.aspx');
  await flush();
  assert.equal(h.requests.length, 2);
  h.navigate('/sites/consuming-site/_layouts/15/viewlsts.aspx', { listItem: undefined });
  h.navigate('/sites/consuming-site/SitePages/News.aspx', { listItem: { id: 2 } });
  await flush();
  assert.equal(h.requests.length, 2);
  assert.equal(h.doc.querySelectorAll('[data-app-footer]').length, 1);
});

test('page-to-page navigation remounts; unrelated notifications do not', async t => {
  const h = setup(t);
  await h.start();
  const host = h.extension.containerEl;
  h.navigate('/sites/consuming-site/SitePages/Home.aspx#anchor');
  assert.equal(h.extension.containerEl, host);
  h.navigate('/sites/consuming-site/SitePages/Other.aspx', { listItem: { id: 2 } });
  assert.notEqual(h.extension.containerEl, host);
  assert.equal(h.stats().unmounts, 1);
});

test('late data or save completion on an excluded screen cannot recreate the footer', async t => {
  let finish;
  const h = setup(t, { get: url => url.includes('EffectiveBasePermissions') ? response({}) :
    new Promise(resolve => { finish = resolve; }) });
  await h.extension.onInit();
  h.navigate('/sites/consuming-site/_layouts/15/viewlsts.aspx');
  const count = h.renders.length;
  finish(response(data));
  await flush();
  assert.equal(h.renders.length, count);
  assert.equal(h.doc.querySelector('[data-app-footer]'), null);
});

test('unsafe URLs, duplicate IDs and blank labels are rejected; ordinary links remain valid', () => {
  for (const url of ['https://example.test', 'http://example.test', '/sites/pulse-FH', '../Home.aspx',
    '#contact', 'mailto:user-2b67c271@example.org', 'tel:+16045551234']) assert.equal(footerData.isSafeFooterUrl(url), true, url);
  for (const url of ['javascript:alert(1)', 'JaVaScRiPt:alert(1)', 'java\nscript:alert(1)',
    'data:text/html,bad', 'file:///C:/data', 'https://example.org/', ' ']) {
    assert.equal(footerData.isSafeFooterUrl(url), false, url);
  }
  for (const mutate of [
    value => { value.sections.push(value.sections[0]); },
    value => { value.sections[0].links.push(value.sections[0].links[0]); },
    value => { value.sections[0].links[0].text = ' '; },
    value => { value.sections[0].links[0].url = 'javascript:alert(1)'; }
  ]) {
    const value = plain(data); mutate(value);
    assert.throws(() => footerData.assertFooterData(value), /unique IDs/);
  }
  footerData.assertFooterData(data);
});

test('readers cannot save, invalid drafts do not write, and apostrophes are escaped for REST', async t => {
  const reader = setup(t);
  await reader.start();
  await assert.rejects(reader.renders.at(-1).onSave(data), /editing is unavailable/);
  assert.equal(reader.requests.filter(request => request.method === 'PUT').length, 0);
  const h = setup(t, { editor: true, properties: {
    dataJsonUrl: "https://example.sharepoint.com/sites/sample-6a32ecd0/code/Jen's footer.json"
  } });
  await h.start();
  const invalid = plain(data); invalid.sections[0].links[0].url = 'data:text/html,bad';
  await assert.rejects(h.renders.at(-1).onSave(invalid), /unique IDs/);
  await h.renders.at(-1).onSave(data);
  assert.match(h.requests.find(request => request.method === 'PUT').url, /Jen%27%27s%20footer.json/);
});

test('cross-tenant configuration never registers, requests data or mounts', async t => {
  const h = setup(t, { properties: { footerSiteUrl: 'https://example.sharepoint.com/sites/sample-8cb6279a' } });
  await h.start();
  assert.equal(h.stats().creations, 0);
  assert.equal(h.stats().listeners, 0);
  assert.equal(h.requests.length, 0);
  assert.equal(h.errors.length, 1);
});
