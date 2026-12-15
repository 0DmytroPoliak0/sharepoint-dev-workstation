// Real React controls/state; browser layout is verified separately.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test, beforeEach, afterEach, after } = require('node:test');
const { JSDOM } = require('jsdom');
const ts = require('typescript');
const footerData = {};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname,
  '../src/extensions/pulseFooter/components/footerData.ts'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2019 }
}).outputText, { exports: footerData, URL, Error });
const dom = new JSDOM('<div id="root"></div>', { url: 'https://example.test/' });
global.window = dom.window;
global.document = dom.window.document;
Object.defineProperty(global, 'navigator', { configurable: true, value: dom.window.navigator });
dom.window.requestAnimationFrame = callback => setTimeout(callback, 0);
dom.window.cancelAnimationFrame = clearTimeout;
// React 17's browser scheduler otherwise leaves a Node MessagePort open after tests.
global.MessageChannel = undefined;
const React = require('react');
const ReactDOM = require('react-dom');
const { act } = require('react-dom/test-utils');
let scrollCalls = [];
dom.window.HTMLElement.prototype.scrollIntoView = function (options) { scrollCalls.push({ element: this, options }); };
const exportsObject = {};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname,
  '../src/extensions/pulseFooter/components/AppFooter.tsx'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.React, target: ts.ScriptTarget.ES2019 }
}).outputText, {
  exports: exportsObject, window: dom.window, document: dom.window.document, Error,
  prompt: (...args) => dom.window.prompt(...args),
  require(name) {
    if (name === 'react') return React;
    if (name === './footerData') return footerData;
    if (name === './AppFooter.module.scss') return { default: new Proxy({}, { get: (_target, key) => key }) };
    throw new Error('Unexpected dependency: ' + name);
  }
});
const { AppFooter } = exportsObject;
const data = { sections: [
  { id: 'sites', title: 'Our sites', links: [
    { id: 'home', text: 'Pulse', url: 'https://example.test/home' },
    { id: 'help', text: 'Help', url: 'https://example.test/help' }
  ] },
  { id: 'support', title: 'Support', links: [] }
] };
const root = document.getElementById('root');
const render = props => act(() => { ReactDOM.render(React.createElement(AppFooter,
  { data, logoUrl: '/logo.png', ...props }), root); });
const button = title => root.querySelector('button[title="' + title + '"]');
const textButton = text => [...root.querySelectorAll('button')].find(element => element.textContent.trim().endsWith(text));
const click = element => {
  assert.ok(element, 'button exists');
  act(() => { element.dispatchEvent(new window.MouseEvent('click', { bubbles: true })); });
};

beforeEach(() => {
  Object.defineProperty(window, 'innerWidth', { configurable: true, writable: true, value: 1280 });
  scrollCalls = [];
  window.prompt = () => { throw new Error('Unexpected prompt'); };
});
afterEach(() => { act(() => { ReactDOM.unmountComponentAtNode(root); }); });
after(() => dom.window.close());

test('desktop shows links and logo immediately, followed by copyright with no collapse control', () => {
  render();
  const footer = root.querySelector('[data-app-footer-root]');
  assert.equal(footer.querySelector('button, [aria-expanded]'), null);
  assert.equal(root.querySelectorAll('a').length, 2);
  assert.equal(root.querySelector('a').href, 'https://example.test/home');
  assert.equal(root.querySelector('a').rel, 'noopener noreferrer');
  const logo = footer.querySelector('img');
  const copy = footer.querySelector('.copy');
  assert.ok(logo);
  assert.match(copy.textContent, /© \d{4} Fraser Health/);
  assert.equal(footer.lastElementChild.contains(copy), true);
  assert.ok(logo.compareDocumentPosition(copy) & window.Node.DOCUMENT_POSITION_FOLLOWING);
  assert.ok(footer.querySelector('a').compareDocumentPosition(copy) & window.Node.DOCUMENT_POSITION_FOLLOWING);
  assert.equal(scrollCalls.length, 0, 'Rendering the footer must not scroll the page');
});

test('mobile read view stays visible across resize and does not intercept Escape', () => {
  window.innerWidth = 400;
  render();
  assert.equal(root.querySelectorAll('a').length, 2);
  const escape = new window.KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true });
  root.querySelector('a').dispatchEvent(escape);
  assert.equal(escape.defaultPrevented, false);
  window.innerWidth = 800;
  act(() => { window.dispatchEvent(new window.Event('resize')); });
  assert.equal(root.querySelectorAll('a').length, 2);
  assert.equal(root.querySelector('[aria-expanded]'), null);
});

test('loaded links render without interaction', () => {
  render({ data: undefined });
  assert.equal(root.querySelectorAll('a').length, 0);
  render();
  assert.equal(root.querySelectorAll('a').length, 2);
  render({ data: JSON.parse(JSON.stringify(data)) });
  assert.equal(root.querySelectorAll('a').length, 2);
});

test('reader has no edit button; editor can enter and cancel editing', () => {
  render({ canEdit: false });
  assert.equal(button('Edit footer'), null);
  render({ canEdit: true });
  click(button('Edit footer'));
  assert.ok(textButton('Save'));
  click(textButton('Cancel'));
  assert.ok(button('Edit footer'));
  assert.equal(root.querySelectorAll('a').length, 2);
});

test('rename/add/delete/reorder actions save the resulting draft', async () => {
  let saved;
  render({ canEdit: true, onSave: async next => { saved = next; } });
  click(button('Edit footer'));
  window.prompt = () => 'Renamed sites';
  click(button('Rename section'));
  const answers = ['New link', 'https://example.test/new'];
  window.prompt = () => answers.shift();
  click(textButton('Add link'));
  const firstSection = root.querySelector('.section');
  const down = [...firstSection.querySelectorAll('.linkRow button')].find(element => element.textContent === '▼');
  click(down);
  click(firstSection.querySelector('button[title="Delete link"]'));
  window.prompt = () => 'New section';
  click(textButton('Add section'));
  await act(async () => { textButton('Save').click(); await Promise.resolve(); });
  assert.equal(saved.sections[0].title, 'Renamed sites');
  assert.deepEqual([...saved.sections[0].links].map(link => link.text), ['Pulse', 'New link']);
  assert.equal(saved.sections.at(-1).title, 'New section');
  assert.ok(button('Edit footer'));
});

test('failed save retains draft, permits retry and blocks simultaneous saves', async () => {
  let calls = 0;
  let finish;
  render({ canEdit: true, onSave: () => { calls++; return new Promise((resolve, reject) => { finish = { resolve, reject }; }); } });
  click(button('Edit footer'));
  window.prompt = () => 'Keep this draft';
  click(button('Rename section'));
  click(textButton('Save'));
  assert.equal(calls, 1);
  assert.equal(textButton('Saving…').disabled, true);
  click(textButton('Saving…'));
  assert.equal(calls, 1);
  await act(async () => { finish.reject(new Error('Forbidden')); await Promise.resolve(); });
  assert.match(root.querySelector('[role="alert"]').textContent, /changes are still here/);
  assert.match(root.textContent, /Keep this draft/);
  click(textButton('Save'));
  assert.equal(calls, 2);
  await act(async () => { finish.resolve(); await Promise.resolve(); });
  assert.ok(button('Edit footer'));
});

test('failed logo is hidden and read failures stay visible in the footer', () => {
  render();
  act(() => { root.querySelector('img').dispatchEvent(new window.Event('error')); });
  assert.equal(root.querySelector('img'), null);
  window.innerWidth = 400;
  act(() => { window.dispatchEvent(new window.Event('resize')); });
  render({ data: undefined, loadError: 'Footer links are not available to this account.' });
  assert.match(root.querySelector('[role="alert"]').textContent, /not available to this account/);
  assert.ok(root.querySelector('.copy'));
  assert.equal(root.querySelector('button'), null);
});

test('incoming data cannot overwrite an unsaved draft; Cancel returns to latest server data', () => {
  render({ canEdit: true });
  click(button('Edit footer'));
  window.prompt = () => 'Keep my unsaved changes';
  click(button('Rename section'));
  const replacement = JSON.parse(JSON.stringify(data));
  replacement.sections[0].title = 'Updated remotely';
  render({ canEdit: true, data: replacement });
  assert.match(root.textContent, /Keep my unsaved changes/);
  click(textButton('Cancel'));
  assert.match(root.textContent, /Updated remotely/);
});

test('unsafe link targets never become clickable, and permission loss exits editing', () => {
  const unsafe = JSON.parse(JSON.stringify(data)); unsafe.sections[0].links[0].url = 'javascript:alert(1)';
  render({ data: unsafe, canEdit: true });
  assert.equal(root.querySelector('a').hasAttribute('href'), false);
  click(button('Edit footer'));
  render({ canEdit: false });
  assert.equal(button('Exit edit'), null);
  assert.equal(textButton('Save'), undefined);
});
