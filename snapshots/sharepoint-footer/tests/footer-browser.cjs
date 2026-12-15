// Local Chromium layout tests; no live tenant. Always uses a temporary browser profile.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const { spawn } = require('node:child_process');
const ts = require('typescript');
const sass = require('sass-embedded');
const repo = path.resolve(__dirname, '..');
const browserPath = process.env.FOOTER_BROWSER_PATH;
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
const pilot = process.argv.includes('--page-flow');

async function main() {
  assert.ok(browserPath && fs.existsSync(browserPath), 'Set FOOTER_BROWSER_PATH to an installed Chromium browser.');
  const output = fs.mkdtempSync(path.join(repo, 'temp', 'footer-browser-'));
  const profile = path.join(output, 'profile');
  const css = sass.compile(path.join(repo, 'src/extensions/pulseFooter/components/AppFooter.module.scss')).css;
  const component = ts.transpileModule(fs.readFileSync(path.join(repo,
    'src/extensions/pulseFooter/components/AppFooter.tsx'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.React, target: ts.ScriptTarget.ES2019 }
  }).outputText;
  const transpile = file => ts.transpileModule(fs.readFileSync(path.join(repo, file), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2019 }
  }).outputText;
  const utility = transpile('src/extensions/pulseFooter/components/footerData.ts');
  const placement = transpile('src/extensions/pulseFooter/footerPlacement.ts');
  const extension = transpile('src/extensions/pulseFooter/PulseFooterApplicationCustomizer.ts');
  const webPart = transpile('src/webparts/pulsePageFooter/PulsePageFooterWebPart.ts');
  const moduleBody = code => '(function(){const exports={};\n' + code + '\nreturn exports;})()';
  const data = JSON.parse(fs.readFileSync(path.join(repo, 'recovered-content/footer.json'), 'utf8'));
  const logo = 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><circle cx="50" cy="50" r="40" fill="white"/></svg>');
  data.sections[0].links.push({ id: 'long', text: 'user-d26b4b40@example.org', url: '#' });
  const boot = `
    const modules = { react: window.React, 'react-dom': window.ReactDOM,
      './AppFooter.module.scss': { default: new Proxy({}, { get: (_target, key) => key }) } };
    const require = name => { if (!(name in modules)) throw Error('Unknown module: ' + name); return modules[name]; };
    modules['./footerData'] = ${moduleBody(utility)};
    modules['./footerPlacement'] = ${moduleBody(placement)};
    modules['./components/footerData'] = modules['./footerData'];
    modules['./components/AppFooter'] = ${moduleBody(component)};
    modules['../../extensions/pulseFooter/components/AppFooter'] = modules['./components/AppFooter'];
    modules['../../extensions/pulseFooter/components/footerData'] = modules['./footerData'];
    modules['@microsoft/sp-application-base'] = { BaseApplicationCustomizer: class { onDispose() {} }, PlaceholderName: { Bottom: 2 } };
    modules['@microsoft/sp-core-library'] = { DisplayMode: { Read: 1, Edit: 2 },
      Log: { info() {}, error(_name, error) { console.error(error); } } };
    modules['@microsoft/sp-http'] = { SPHttpClient: { configurations: { v1: {} } } };
    modules['@microsoft/sp-page-context'] = { SPPermission: class {
      static editListItems = 4; constructor(bits) { this.bits = bits; }
      hasPermission(permission) { return (this.bits.Low & permission) === permission; }
    } };
    modules.PulseFooterApplicationCustomizerStrings = { Title: 'Footer' };
    const event = () => ({ handlers: new Map(), add(owner, handler) { this.handlers.set(owner, handler); },
      remove(owner) { this.handlers.delete(owner); }, raise() { for (const [owner, handler] of this.handlers) handler.call(owner); } });
    const changed = event(), navigated = event();
    window.__footerData = ${JSON.stringify(data)};
    const response = json => ({ ok: true, status: 200, json: async () => json });
    const params = new URLSearchParams(location.search);
    if (params.has('document')) document.body.classList.add('document-scroll');
    if (params.has('short')) document.querySelector('.page-copy').style.minHeight = '84px';
    if (params.has('overflow-wrapper')) document.body.classList.add('overflow-wrapper');
    if (params.has('unsafe-wrapper')) document.body.classList.add('overflow-wrapper', 'unsafe-wrapper');
    document.querySelector('footer').hidden = !params.has('native');
    const FooterExtension = ${moduleBody(extension)}.default;
    const footer = new FooterExtension();
    footer.properties = { footerSiteUrl: location.origin + '/sites/central',
      logoImageUrl: location.origin + '/sites/central/logo.svg' };
    footer.context = {
      application: { navigatedEvent: navigated },
      pageContext: { web: { absoluteUrl: location.origin + '/sites/pilot' },
        list: { serverRelativeUrl: '/sites/pilot/SitePages' }, listItem: { id: 1 } },
      placeholderProvider: { changedEvent: changed, tryCreateContent() { throw Error('Unexpected docked placeholder'); } },
      spHttpClient: {
        get: async url => url.includes('EffectiveBasePermissions') ?
          (params.has('guest') || params.has('guest-asset-denied') ? { ok: false, status: 403 } :
            response({ EffectiveBasePermissions: { High: 0, Low: params.has('reader') ? 0 : 4 } })) :
          (params.has('missingFile') ? { ok: false, status: 404 } :
            params.has('guest-asset-denied') ? { ok: false, status: 403 } : response(window.__footerData)),
        fetch: async (_url, _config, settings) => {
          if (window.__failSave) return { ok: false, status: 403 };
          window.__saved = JSON.parse(settings.body); return response({});
        }
      }
    };
    window.__navigate = path => {
      history.pushState({}, '', path);
      footer.context.pageContext.listItem = /\\/SitePages\\/(?!Forms\\/).+\\.aspx/i.test(path) ? { id: path.includes('Home.aspx') ? 1 : 2 } : undefined;
      navigated.raise(); changed.raise();
    };
    window.__notify = () => changed.raise();
    if (${pilot}) {
      modules['@microsoft/sp-webpart-base'] = { BaseClientSideWebPart: class {
        async onInit() {} onDispose() {}
      } };
      const WebPart = ${moduleBody(webPart)}.default;
      const part = new WebPart();
      part.domElement = document.getElementById('footer-host');
      part.displayMode = params.has('authoring') ? 2 : 1;
      window.__requests = [];
      const testHost = 'https://example.sharepoint.com';
      part.context = {
        pageContext: { web: { absoluteUrl: (params.has('wrongTenant') ? 'https://example.test' : testHost) + '/sites/pilot' } },
        spHttpClient: {
          async get(url) {
            window.__requests.push({ method: 'GET', url });
            if (!url.startsWith(testHost + '/sites/pulse-jen-fh/')) throw Error('Unexpected test asset URL: ' + url);
            if (url.includes('EffectiveBasePermissions')) {
              return response({ EffectiveBasePermissions: { High: 0, Low: params.has('reader') ? 0 : 4 } });
            }
            if (params.has('missingFile')) return { ok: false, status: 404 };
            return response(window.__footerData);
          },
          async fetch(url, _config, settings) {
            window.__requests.push({ method: settings.method, url, headers: settings.headers });
            if (!url.startsWith(testHost + '/sites/pulse-jen-fh/_api/') || !url.endsWith('/$value') ||
              settings.method !== 'PUT' || settings.headers['IF-MATCH'] !== '*') throw Error('Unexpected write');
            if (window.__failSave) return { ok: false, status: 403 };
            window.__saved = JSON.parse(settings.body); return response({});
          }
        }
      };
      window.__pageFooter = part;
      part.onInit().then(() => { part.render(); window.__pageFooterReady = true; });
    } else {
      window.__extension = footer;
      footer.onInit();
    }
  `;
  const html = '<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<style>html,body{margin:0;height:100%;font-family:"Segoe UI",sans-serif}body{height:100vh;height:100dvh;display:flex;flex-direction:column}' +
    'header{flex:none;height:64px;background:#005293;color:white;display:flex;align-items:center;padding:0 20px}' +
    'main{flex:1;min-height:0;overflow:auto}.page-copy{min-height:1800px;padding:20px;box-sizing:border-box}' +
    // The tenant DOM showed a viewport-height wrapper with overflow:visible,
    // a full-height child and a canvas taller than the wrapper.
    'body.overflow-wrapper #canvas-shell{height:100%;overflow:visible}' +
    'body.overflow-wrapper #canvas-body{position:relative}' +
    'body.overflow-wrapper .page-copy{min-height:2003px}' +
    'body.unsafe-wrapper #canvas-body{display:flex;flex-direction:row;height:100%;overflow:visible}' +
    'body.document-scroll{height:auto;display:block}body.document-scroll main{overflow:visible}' +
    '#footer-host{flex:none;min-width:0;--fontFamilyCustomFont500:"Segoe UI",sans-serif}' +
    '#navigation{display:none;position:fixed;inset:0 auto 0 0;width:220px;background:white;z-index:10}' + css +
    '</style></head><body><header>Pulse — local footer verification</header><main><div id="canvas-shell"><div id="canvas-body">' +
    '<div id="spPageCanvasContent" class="page-copy">Page content</div><div id="comments">Comments</div></div></div>' +
    '<footer hidden><div data-automationid="SimpleFooter"><span id="native-copy">Native links</span></div></footer>' +
    (pilot ? '<div id="footer-host"></div></main>' : '</main><div id="bottom-placeholder"></div>') +
    '<aside id="navigation">Edit navigation</aside>' +
    '<script src="/react.js"></script><script src="/react-dom.js"></script><script src="/footer.js"></script></body></html>';
  const routes = {
    '/': ['text/html', html],
    '/react.js': ['text/javascript', fs.readFileSync(path.join(repo, 'node_modules/react/umd/react.development.js'))],
    '/react-dom.js': ['text/javascript', fs.readFileSync(path.join(repo, 'node_modules/react-dom/umd/react-dom.development.js'))],
    '/footer.js': ['text/javascript', boot],
    '/sites/central/logo.svg': ['image/svg+xml', decodeURIComponent(logo.split(',')[1])]
  };
  const server = http.createServer((req, res) => {
    const route = routes[req.url] || (req.url.startsWith('/sites/pilot/') ? routes['/'] : undefined);
    res.writeHead(route ? 200 : 404, { 'content-type': (route ? route[0] : 'text/plain') + '; charset=utf-8' });
    res.end(route ? route[1] : 'Not found');
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const browser = spawn(browserPath, ['--headless=new', '--disable-gpu', '--no-first-run', '--disable-extensions',
    '--disable-background-networking', '--no-default-browser-check',
    '--remote-debugging-port=0', '--remote-debugging-address=127.0.0.1', '--user-data-dir=' + profile, 'about:blank'],
  { windowsHide: true, stdio: 'ignore' });
  let ws;
  const pending = new Map();
  const runtimeErrors = [];
  const interceptErrors = [];
  let sequence = 0;
  const command = (method, params = {}) => new Promise((resolve, reject) => {
    const id = ++sequence;
    const timer = setTimeout(() => { pending.delete(id); reject(new Error('CDP timeout: ' + method)); }, 20000);
    pending.set(id, { resolve, reject, timer });
    ws.send(JSON.stringify({ id, method, params }));
  });
  try {
    const portFile = path.join(profile, 'DevToolsActivePort');
    let port;
    for (let i = 0; i < 100 && !port; i++) {
      try {
        const value = fs.readFileSync(portFile, 'utf8').split(/\r?\n/)[0];
        if (/^\d+$/.test(value)) port = value;
      } catch (error) {
        if (!['ENOENT', 'EBUSY', 'EPERM'].includes(error.code)) throw error;
      }
      if (!port) await pause(100);
    }
    assert.ok(port, 'Headless browser did not expose a debugging port.');
    const target = await (await fetch('http://127.0.0.1:' + port + '/json/new?about:blank', { method: 'PUT' })).json();
    ws = new WebSocket(target.webSocketDebuggerUrl);
    await new Promise((resolve, reject) => { ws.addEventListener('open', resolve, { once: true }); ws.addEventListener('error', reject, { once: true }); });
    ws.addEventListener('message', event => {
      const message = JSON.parse(event.data);
      if (message.method === 'Runtime.exceptionThrown') runtimeErrors.push(message.params.exceptionDetails);
      if (message.method === 'Fetch.requestPaused') {
        const { requestId, request } = message.params;
        const isLogo = request.url === 'https://example.sharepoint.com/sites/sample-514f07b0/SiteAssets/PulseLogos/Pulse-footer-logo.png';
        if (!isLogo) interceptErrors.push('Unexpected external request: ' + request.url);
        const reply = isLogo ? command('Fetch.fulfillRequest', { requestId, responseCode: 200,
          responseHeaders: [{ name: 'Content-Type', value: 'image/svg+xml' }],
          body: Buffer.from(decodeURIComponent(logo.split(',')[1])).toString('base64') })
          : command('Fetch.failRequest', { requestId, errorReason: 'BlockedByClient' });
        reply.catch(error => interceptErrors.push(String(error)));
      }
      const job = pending.get(message.id);
      if (!job) return;
      pending.delete(message.id); clearTimeout(job.timer);
      if (message.error) job.reject(new Error(JSON.stringify(message.error))); else job.resolve(message.result);
    });
    await command('Runtime.enable');
    if (pilot) await command('Fetch.enable', { patterns: [{ urlPattern: 'https://*' }] });
    const evaluate = async expression => {
      if (typeof expression === 'function') expression = '(' + expression.toString() + ')()';
      const result = await command('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
      if (result.exceptionDetails) throw new Error(JSON.stringify(result.exceptionDetails));
      return result.result.value;
    };
    const waitForReact = () => evaluate(async () => {
      for (let i = 0; i < 100; i++) {
        if (document.querySelector('[data-app-footer-root]')) { await new Promise(r => setTimeout(r, 50)); return true; }
        await new Promise(r => setTimeout(r, 50));
      }
      const boxes = ['html', 'body', 'main', '#canvas-shell', '#canvas-body', '#spPageCanvasContent', '#comments', 'footer'].map(selector => {
        const el = document.querySelector(selector);
        if (!el) return { selector };
        const { top, bottom } = el.getBoundingClientRect();
        return { selector, top, bottom, scrollTop: el.scrollTop, scrollHeight: el.scrollHeight, clientHeight: el.clientHeight };
      });
      throw Error('Footer did not render on ' + location.pathname + location.search + ' at ' +
        innerWidth + 'x' + innerHeight + ': ' + JSON.stringify(boxes));
    });
    const screenshot = async name => {
      const result = await command('Page.captureScreenshot', { format: 'png' });
      fs.writeFileSync(path.join(output, name + '.png'), Buffer.from(result.data, 'base64'));
    };
    {
      const origin = 'http://127.0.0.1:' + server.address().port;
      const open = async (query = '') => {
        await command('Page.navigate', { url: origin + '/sites/pilot/SitePages/Home.aspx' + query });
        await waitForReact();
      };
      const results = [];
      const layouts = [[240, 640, false, false], [320, 740, false, false],
        [400, 741, false, false], [768, 1024, false, false], [1440, 900, false, !pilot],
        [740, 360, false, false], [400, 741, true, !pilot]];
      if (!pilot) layouts.push([526, 574, false, false, true], [1440, 900, false, false, true]);
      for (const [width, height, documentScroll, native, overflowWrapper = false] of layouts) {
        await command('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 1024 });
        await open('?' + [documentScroll ? 'document' : '', native ? 'native' : '',
          overflowWrapper ? 'overflow-wrapper' : ''].filter(Boolean).join('&'));
        if (overflowWrapper) {
          const placement = await evaluate(() => {
            const footer = document.querySelector('[data-pulse-footer-placement]');
            const wrapper = document.querySelector('#canvas-shell');
            const comments = document.querySelector('#comments');
            return { wrapperOverflows: wrapper.scrollHeight > wrapper.clientHeight,
              footerBelowComments: footer.getBoundingClientRect().top >= comments.getBoundingClientRect().bottom - 1 };
          });
          assert.deepEqual(placement, { wrapperOverflows: true, footerBelowComments: true },
            'Footer must be below the canvas and comments even when their wrapper is viewport-height');
        }
        if (!pilot) {
          const mounted = await evaluate(() => {
            const host = document.querySelector('[data-pulse-footer-placement]');
            return { kind: host.dataset.pulseFooterPlacement, inPage: !!host.closest('main'),
              nativeHidden: getComputedStyle(document.getElementById('native-copy')).display === 'none' };
          });
          assert.equal(mounted.kind, native ? 'native' : 'canvas');
          assert.equal(mounted.inPage, true);
          if (native) assert.equal(mounted.nativeHidden, true, 'Do not show two footers');
        }
        if (width === 400 && !documentScroll) await screenshot('phone-page-top');
        const state = await evaluate(async () => {
          const page = document.body.classList.contains('document-scroll') ? document.scrollingElement : document.querySelector('main');
          const footer = document.querySelector('[data-app-footer-root]');
          const region = footer.querySelector('.content');
          const logo = footer.querySelector('img');
          const copy = footer.querySelector('.copy');
          const top = () => footer.getBoundingClientRect().top;
          if (top() < innerHeight) throw Error('Long page must start with its full footer off-screen');
          if (footer.querySelector('[aria-expanded]')) throw Error('Footer disclosure must not exist');
          if (region.querySelectorAll('a').length !== 15 || !logo ||
            copy.getBoundingClientRect().top < Math.max(region.getBoundingClientRect().bottom, logo.getBoundingClientRect().bottom)) {
            throw Error('Links and logo must render immediately, with copyright below both');
          }
          const initial = top();
          page.scrollTop = 450;
          if (top() < innerHeight || Math.abs(initial - top() - 450) > 1) throw Error('Footer must move with the page');
          page.scrollTop = page.scrollHeight;
          if (copy.getBoundingClientRect().bottom > innerHeight + 1) throw Error('Copyright must be reachable at the page end');
          const bounded = [footer, region].map(el => {
            const style = getComputedStyle(el);
            return { overflowY: style.overflowY, maxHeight: style.maxHeight };
          });
          if (bounded.some(style => style.overflowY !== 'visible' || style.maxHeight !== 'none')) {
            throw Error('Footer must have no independent vertical scrolling or cap: ' + JSON.stringify(bounded));
          }
          region.scrollTop = 1000;
          if (region.scrollTop !== 0) throw Error('Panel can scroll independently');
          if (page.scrollWidth > page.clientWidth + 1) throw Error('Page overflow in read view');
          page.scrollTop = 0;
          if (top() < innerHeight) throw Error('Footer remained visible above the page end');
          const edit = footer.querySelector('button[title="Edit footer"]');
          edit.scrollIntoView({ block: 'nearest' }); edit.click();
          window.prompt = () => 'Browser verified flow draft';
          footer.querySelector('button[title="Rename section"]').click();
          page.scrollTop = page.scrollHeight;
          const save = [...footer.querySelectorAll('button')].find(el => el.textContent.trim() === 'Save');
          const box = save.getBoundingClientRect();
          if (box.top < 0 || box.bottom > innerHeight + 1) throw Error('Save is not reachable with page scrolling');
          window.__failSave = true; save.click(); await new Promise(r => setTimeout(r, 30));
          if (!footer.querySelector('[role="alert"]') || !footer.textContent.includes('Browser verified flow draft')) {
            throw Error('Failed save did not retain draft');
          }
          window.__failSave = false; save.click(); await new Promise(r => setTimeout(r, 30));
          if (window.__saved?.sections[0].title !== 'Browser verified flow draft' ||
            !footer.querySelector('button[title="Edit footer"]')) throw Error('Save retry failed');
          if (page.scrollWidth > page.clientWidth + 1) throw Error('Page overflow in edit view');
          const wheelStart = Math.min(page.scrollHeight - page.clientHeight - 100,
            page.scrollTop + footer.getBoundingClientRect().top - innerHeight / 2);
          page.scrollTop = Math.max(0, wheelStart);
          const regionBox = region.getBoundingClientRect();
          const position = { x: Math.floor(regionBox.left + regionBox.width / 2),
            y: Math.floor(Math.max(regionBox.top + 2, Math.min(innerHeight - 10, regionBox.bottom - 5))), start: page.scrollTop };
          if (!region.contains(document.elementFromPoint(position.x, position.y))) throw Error('Wheel target must be inside the footer');
          return { bounded, links: region.querySelectorAll('a').length, logo: !!logo, copyrightLast: true, position };
        });
        await command('Input.dispatchMouseEvent', { type: 'mouseWheel', x: state.position.x, y: state.position.y, deltaX: 0, deltaY: 85 });
        const wheel = await evaluate(async () => {
          const page = document.body.classList.contains('document-scroll') ? document.scrollingElement : document.querySelector('main');
          await new Promise(r => setTimeout(r, 140));
          return { page: page.scrollTop, panel: document.querySelector('[data-app-footer-root] .content').scrollTop };
        });
        assert.ok(wheel.page > state.position.start && wheel.panel === 0, 'Wheel over footer must scroll the page only');
        if (width === 400 && !documentScroll) {
          await command('Emulation.setTouchEmulationEnabled', { enabled: true });
          const swipe = await evaluate(async () => {
            const page = document.querySelector('main');
            const footer = document.querySelector('[data-app-footer-root]');
            page.scrollTop = page.scrollHeight - page.clientHeight - 250;
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
             const region = footer.querySelector('.content');
            const box = region.getBoundingClientRect();
            const x = Math.floor(box.left + box.width / 2);
            const y = Math.floor(Math.min(innerHeight - 10, box.bottom - 5));
            if (!region.contains(document.elementFromPoint(x, y))) throw Error('Swipe must start inside the footer');
            return { x, y, start: page.scrollTop };
          });
          try {
            await command('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: swipe.x, y: swipe.y }] });
            for (const distance of [25, 50, 75, 100, 125]) {
              await pause(30);
              await command('Input.dispatchTouchEvent', { type: 'touchMove',
                touchPoints: [{ x: swipe.x, y: swipe.y - distance }] });
            }
            await command('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
            const moved = await evaluate(async () => {
              await new Promise(r => setTimeout(r, 140));
               return { page: document.querySelector('main').scrollTop,
                 panel: document.querySelector('[data-app-footer-root] .content').scrollTop };
            });
            assert.ok(moved.page > swipe.start && moved.panel === 0,
              'Touch swipe must scroll the page only: ' + JSON.stringify({ start: swipe.start, ...moved }));
          } finally {
            await command('Emulation.setTouchEmulationEnabled', { enabled: false });
          }
        }
        if (width === 400 && !documentScroll) await screenshot('phone-page-end');
        const overlay = await evaluate(() => {
          const nav = document.getElementById('navigation');
          const footer = document.querySelector('[data-app-footer-root]');
          const y = Math.min(innerHeight - 5, Math.max(footer.getBoundingClientRect().top + 10, 68));
          nav.style.display = 'block';
          const onTop = nav.contains(document.elementFromPoint(8, y));
          nav.style.display = 'none';
          return onTop;
        });
        assert.equal(overlay, true, 'Navigation layer must remain above the footer');
        results.push({ width, height, documentScroll, native, overflowWrapper, ...state, wheelMovedPageOnly: true, navigationAbove: overlay });
      }
      await open('?short');
      assert.equal(await evaluate(() => {
         const page = document.querySelector('main');
         page.scrollTop = page.scrollHeight;
        const footer = document.querySelector('[data-app-footer-root]').getBoundingClientRect();
         return footer.top >= document.querySelector('.page-copy').getBoundingClientRect().bottom - 1 &&
           footer.bottom <= innerHeight + 1;
      }), true, 'Short page still ends naturally in the footer');
       for (const flag of pilot ? ['reader', 'authoring', 'missingFile'] : ['reader', 'guest', 'missingFile', 'guest-asset-denied']) {
        await open('?' + flag);
        const result = await evaluate(() => {
          const footer = document.querySelector('[data-app-footer-root]');
          return { editor: !!footer.querySelector('button[title="Edit footer"]'),
             links: footer.querySelectorAll('a').length, error: footer.querySelector('[role="alert"]')?.textContent || '',
             copyright: !!footer.querySelector('.copy') };
        });
         const denied = flag === 'guest-asset-denied';
         const missing = flag === 'missingFile';
         assert.equal(result.editor, false, flag);
         assert.equal(result.links, denied || missing ? 0 : 15, flag);
         assert.equal(result.copyright, true, flag);
         if (denied || missing) assert.match(result.error, denied ? /not available to this account/ : /could not be loaded/);
         else assert.equal(result.error, '', flag);
      }
      if (pilot) {
        await command('Page.navigate', { url: origin + '/sites/pilot/SitePages/Home.aspx?wrongTenant' });
        const blocked = await evaluate(async () => {
          for (let i = 0; i < 100 && !window.__pageFooterReady; i++) await new Promise(r => setTimeout(r, 25));
          if (!window.__pageFooterReady) throw Error('Web part did not initialize');
          return window.__requests.length === 0 && !document.querySelector('[data-app-footer-root]');
        });
        assert.equal(blocked, true, 'Wrong tenant makes no network calls and renders no footer');
      } else {
         for (const [width, height] of [[826, 825], [1440, 900]]) {
           await command('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 1024 });
           await open('?late-layout');
           for (const softNavigation of [false, true]) {
             if (softNavigation) {
               await evaluate(() => {
                 document.getElementById('canvas-shell').style.removeProperty('height');
                 window.__navigate('/sites/pilot/SitePages/News.aspx');
               });
               await waitForReact();
             }
             const before = await evaluate(() => {
               window.__layoutFooter = document.querySelector('[data-app-footer]');
               return document.getElementById('spPageCanvasContent').clientHeight;
             });
             await evaluate(() => {
               document.getElementById('canvas-shell').style.height = '100%';
               document.querySelector('main').scrollTop = 500;
             });
             await pause(150);
             const after = await evaluate(() => {
               const footer = document.querySelector('[data-app-footer]');
               const canvas = document.getElementById('spPageCanvasContent');
               return { height: canvas.clientHeight, sameHost: footer === window.__layoutFooter,
                 noOverlap: !!footer && footer.getBoundingClientRect().top >= document.getElementById('comments').getBoundingClientRect().bottom - 1 };
             });
             assert.deepEqual(after, { height: before, sameHost: true, noOverlap: true },
               'Wrapper-only layout changes must recheck placement without reload or viewport resize (' + width + ', SPA=' + softNavigation + ')');
           }
         }
        await command('Page.navigate', { url: origin + '/sites/pilot/SitePages/Home.aspx?unsafe-wrapper' });
        assert.equal(await evaluate(async () => {
          for (let i = 0; i < 100 && !window.__extension; i++) await new Promise(r => setTimeout(r, 25));
          await new Promise(r => setTimeout(r, 100));
          const wrapper = document.querySelector('#canvas-shell');
          return !!window.__extension && wrapper.scrollHeight > wrapper.clientHeight &&
            !document.querySelector('[data-app-footer-root], [data-pulse-footer-probe]');
        }), true, 'When no measured insertion can go below the content, render nothing and leave no probe');
        await open();
        assert.equal(await evaluate(() => {
          window.__navigate('/sites/pilot/_layouts/15/viewlsts.aspx');
          if (document.querySelector('[data-app-footer-root]')) return false;
          window.__navigate('/sites/pilot/SitePages/News.aspx');
          window.__notify();
          return document.querySelectorAll('[data-app-footer-root]').length === 1 &&
             !!document.querySelector('[data-app-footer-root] a');
         }), true, 'Site Contents has no footer; returning to a page shows one complete footer');
      }
      assert.deepEqual(interceptErrors, []);
      assert.equal(runtimeErrors.length, 0, JSON.stringify(runtimeErrors));
      fs.writeFileSync(path.join(output, 'page-flow-results.json'), JSON.stringify(results, null, 2));
      console.log(JSON.stringify({ mode: pilot ? 'web part' : 'in-place extension', pageFlowPassed: results.length,
        shortPagePassed: true, permissionAndMissingFilePassed: true, scopePassed: true, output }, null, 2));
      await command('Browser.close');
    }
  } finally {
    for (const job of pending.values()) { clearTimeout(job.timer); job.reject(new Error('Browser closed')); }
    ws?.close(); browser.kill(); server.close();
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
