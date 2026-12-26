// The connector runs in the trusted top-level page before the official entry.
import test from 'node:test';
import assert from 'node:assert/strict';
import {existsSync, mkdtempSync, mkdirSync, readFileSync, rmSync, symlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';
import vm from 'node:vm';

function page() {
  const logs = [], frames = [], listeners = {};
  let element, changed;
  const window = {
    webkit: {messageHandlers: {log: {postMessage(entry) { logs.push(entry.event); }}}},
    addEventListener() {},
  };
  const document = {
    addEventListener() {},
    querySelector(selector) {
      if (selector.includes('[contenteditable="true"]') && element?.readOnly) return null;
      if (selector.includes('[data-lexical-editor="true"]') && element?.placeholder) return null;
      return selector.includes('[data-composer-input]') ? element : null;
    },
  };
  class Worker { addEventListener(name, fn) { listeners[name] = fn; } }
  class MutationObserver {
    constructor(callback) { changed = callback; }
    observe() {}
    disconnect() { changed = undefined; }
  }
  const source = readFileSync(new URL('./connector.js', import.meta.url), 'utf8')
    .replace("import {connectWorkerHost} from './client.js';", '');
  vm.runInNewContext(source, {
    Worker, window, document, MutationObserver, connectWorkerHost: async () => {},
    requestAnimationFrame: fn => frames.push(fn),
  });
  return {
    logs, window,
    mount(el) { element = el; changed?.(); },
    install() { listeners.message({data: {t: 'candidate-log', event: 'installed'}, stopImmediatePropagation() {}}); },
    paint() { for (const fn of frames.splice(0)) fn(); },
  };
}

test('first usable workspace is measured only after the official composer is mounted and painted', () => {
  const app = page();
  app.install();
  app.paint();
  assert.ok(!app.logs.includes('workbench-ready'));
  app.mount({});
  assert.ok(!app.logs.includes('workbench-ready'));
  app.paint();
  app.paint();
  app.mount({});
  app.paint();
  assert.equal(app.logs.filter(event => event === 'workbench-ready').length, 1);
});

test('read-only placeholders are excluded and an editor removed before paint is retried', () => {
  const app = page();
  app.install();
  for (const element of [{readOnly: true}, {placeholder: true}]) {
    app.mount(element);
    app.paint();
    app.paint();
    assert.ok(!app.logs.includes('workbench-ready'));
  }
  app.mount({});
  app.paint();
  app.mount(null);
  app.paint();
  assert.ok(!app.logs.includes('workbench-ready'));
  app.mount({});
  app.paint();
  app.paint();
  assert.ok(app.logs.includes('workbench-ready'));
});

test('native transfer writes the current editor once, without sending or overwriting a restored draft', async () => {
  const {acceptNativeDraft} = await import('./prepare.mjs');
  let edits = 0;
  // The onboarding dialog makes the page inert while the session's Lexical model
  // remains writable. Only its own editor may decide to accept a programmatic draft.
  const root = {isContentEditable: false};
  const runtime = {
    editor: {getRootElement: () => root, isComposing: () => false, isEditable: () => true},
    projection: {clipboardText: ''},
    setDraft(text) { edits++; this.projection.clipboardText = text; },
  };
  const app = page();
  assert.equal(app.window.candidateWriteDraft('hello'), 'unavailable');
  root.harnessDraft = text => acceptNativeDraft(runtime, root, text);
  app.mount(root);
  const text = "中文 ☁️\n第二段\n    \x60quoted\x60 ' $ { }\n";
  assert.equal(app.window.candidateWriteDraft(text), 'accepted');
  assert.equal(runtime.projection.clipboardText, text);
  assert.equal(app.window.candidateWriteDraft(text), 'accepted');
  assert.equal(app.window.candidateWriteDraft('new'), 'occupied');
  assert.equal(edits, 1);
  runtime.projection.clipboardText = '';
  runtime.editor.isComposing = () => true;
  assert.equal(app.window.candidateWriteDraft('change'), 'busy');
  runtime.editor.isComposing = () => false;
  assert.equal(app.window.candidateWriteDraft('\ufffc'), 'unsupported');
  runtime.editor.getRootElement = () => null;
  assert.equal(app.window.candidateWriteDraft('change'), 'unavailable');
  assert.equal(edits, 1);
});

test('native draft backup is optional, bounded, and cannot break the official editor', async () => {
  const {patchComposerClient} = await import('./prepare.mjs');
  const seam = 'bindDraftMirror: (write) => inputHub.shell(sessionId).bindMirror(write),';
  const editor = 'const unregister = Eu(O$1(this.editor), this.editor.registerCommand(Mn$1,';
  const source = patchComposerClient('({' + seam + '})\n// editor\n' + editor);
  const webkit = {messageHandlers: {}};
  const inputHub = {shell: () => ({bindMirror: callback => callback})};
  const client = vm.runInNewContext(source.split('// editor')[0], {inputHub, webkit, sessionId: 's1'});
  const saved = [], copies = [];
  const type = client.bindDraftMirror(text => saved.push(text));
  type('disabled');
  webkit.messageHandlers.workbenchDraft = {postMessage: value => copies.push(value)};
  const message = '你好 👋\n';
  type(message);
  type('x'.repeat(65537));
  type('');
  webkit.messageHandlers.workbenchDraft = {postMessage() { throw new Error('detached'); }};
  type('still typing');
  assert.deepEqual(saved, ['disabled', message, 'x'.repeat(65537), '', 'still typing']);
  assert.deepEqual(JSON.parse(JSON.stringify(copies)), [
    {session: 's1', text: message}, {session: 's1', tooLarge: true}, {session: 's1', text: ''},
  ]);
  assert.throws(() => patchComposerClient(editor), /Upstream anchor changed/);
});

test('opening a blank conversation never compiles grammars, real code still loads its language', async () => {
  const {patchFrontend} = await import('./prepare.mjs');
  const fixture = 'let z3; function Kk(){const e=Rd({themes:[Zk],langs:Bk,engine:qk});'
    + 'for(const n of Gk)e.codeToTokens(n.code,{lang:n.lang,theme:"css-variables",tokenizeTimeLimit:0});return e}'
    + 'function gr(){return z3??=Kk(),z3}setTimeout(()=>{gr()},0).unref?.();';
  const compiled = [];
  const app = vm.createContext({
    Zk: {}, Bk: [], qk: {}, Rd: () => ({codeToTokens: code => compiled.push(code)}),
    Gk: [{lang: 'typescript', code: 'background example'}],
    setTimeout(fn) { fn(); return {}; },
  });
  vm.runInContext(patchFrontend(fixture), app);
  assert.deepEqual(compiled, []);
  vm.runInContext('gr().codeToTokens("real code")', app);
  assert.deepEqual(compiled, ['real code']);
  assert.throws(() => patchFrontend(fixture.replace('gr()},0)', 'gr()},5)')), /anchor/);
});

test('production bundle loading preserves the script bytes without fetching a debugger-only map', async () => {
  const {patchClient} = await import('./prepare.mjs');
  const body = 'const source = await localizeSourceMap(await response.text(), url, this.fetch);';
  const source = 'console.log("中文");\n//# sourceMappingURL=debug.map';
  const load = vm.runInNewContext('(async response => {' + patchClient(body) + 'return new Blob([source]);})', {Blob});
  assert.equal(await (await load(new Response(source))).text(), source);
  assert.throws(() => patchClient(body + body), /anchor/);
});

function scratch(t) {
  const root = mkdtempSync(join(tmpdir(), 'harness-web-test-'));
  t.after(() => rmSync(root, {recursive: true}));
  return root;
}

const modules = resolve(process.env.HARNESS_TEST_MODULES ||
  fileURLToPath(new URL('../../build/test-dependencies/harness/node_modules', import.meta.url)));
const registryFile = join(modules, '@deepseek-ai/dsh-client-modules/lib/index.js');
const workerBuffer = new URL('../../build/worker-dependencies/node_modules/buffer/index.js', import.meta.url);

test('script conversion respects byte views and the Worker Buffer rules for malformed UTF-8',
  {skip: !existsSync(workerBuffer) && 'Worker Buffer not prepared'}, async () => {
    const {patchClientModules} = await import('./prepare.mjs');
    const {Buffer} = await import(workerBuffer);
    const prepare = 'function prepareSource(resource) {\n\tlet source = resource.bundle.toString("utf8");\n\treturn source;\n}';
    const combo = 'function comboScript(input, sourceMapUrl) {\n\t'
      + 'return Buffer.from(sourceMapUrl === void 0 ? input : `${input}//# sourceMappingURL=${sourceMapUrl}\\n`);\n}';
    class PaddedEncoder extends TextEncoder {
      encode(text) { return super.encode('!' + text + '!').subarray(1, -1); }
    }
    const convert = vm.runInNewContext(patchClientModules(prepare + '\n' + combo)
      + '\nbundle => comboScript(prepareSource({bundle}))', {Buffer, TextDecoder, TextEncoder: PaddedEncoder});
    for (const bytes of [Buffer.from('!\uFEFF中文 👋!'), Buffer.from([33, 0xf0, 0x9f, 33])]) {
      const bundle = bytes.slice(1, -1);
      assert.deepEqual(convert(bundle), Buffer.from(bundle.toString('utf8')));
    }
    for (const changed of [prepare, combo, prepare + prepare + combo, prepare + combo + combo]) {
      assert.throws(() => patchClientModules(changed), /Upstream anchor changed/);
    }
  });

test('official startup batches, dynamic plugins and their source maps retain identical bytes',
  {skip: !existsSync(registryFile) && 'official client modules not prepared'}, async t => {
    const {patchClientModules} = await import('./prepare.mjs');
    const root = scratch(t);
    const file = join(root, 'patched.mjs');
    symlinkSync(modules, join(root, 'node_modules'));
    writeFileSync(file, patchClientModules(readFileSync(registryFile, 'utf8')));
    const {Context} = await import(pathToFileURL(join(modules, '@deepseek-ai/cordis/lib/index.js')));
    const parent = {tree: {ctx: {baseUrl: pathToFileURL(file).href}}};
    const entries = ['@deepseek-ai/dsh-client-modules', '@deepseek-ai/dsh-client-ui-chat']
      .map(name => ({options: {name}, fiber: {}, parent}));
    async function open(path) {
      const {ClientModuleRegistry} = await import(pathToFileURL(path));
      const ctx = new Context();
      ctx.provide('loader', {entries: () => entries});
      return new ClientModuleRegistry(ctx);
    }
    const official = await open(registryFile), patched = await open(file);
    assert.deepEqual(patched.graph(), official.graph());
    assert.deepEqual(patched.graph().batches.map(row => row.phase), ['bootstrap', 'application']);
    async function body(registry, url) {
      const response = await registry.fetchBundle(new Request(new URL(url, 'https://dsh.invalid/')));
      assert.equal(response.status, 200);
      return Buffer.from(await response.arrayBuffer());
    }
    async function compare(url) {
      for (const resource of [url, url.replaceAll('.js', '.js.map')]) {
        assert.deepEqual(await body(patched, resource), await body(official, resource), resource);
      }
    }
    for (const {url} of official.graph().batches) await compare(url);

    // Register a new package after startup, then request its on-demand sibling chunk.
    writeFileSync(join(root, 'package.json'), JSON.stringify({
      name: 'late-plugin', dsh: {client: {platform: 'web'}}, exports: {'./client': './client.js'},
    }));
    const name = join(root, 'client.js');
    writeFileSync(name, '\uFEFFplugin("中文 👋");\r\n//# sourceMappingURL=old.map\r\n//# sourceURL=plugin/main.js\r\n');
    writeFileSync(join(root, 'client.lazy.js'), Buffer.from([0x2f, 0x2f, 0xed, 0xa0, 0x80, 0xf0, 0x9f]));
    const entry = {options: {name}, fiber: {}, parent};
    entries.push(entry);
    for (const registry of [official, patched]) registry.ctx.emit('internal/plugin', {entry});
    await Promise.resolve();
    assert.deepEqual(patched.graph(), official.graph());
    const plugin = official.graph().entries.find(row => row.id === 'late-plugin');
    await compare(plugin.url);
    await compare(`plugins/late-plugin/client.lazy.js?rev=${plugin.rev}`);
    await compare(official.graph().batches.find(row => row.phase === 'application').url);
  });

test('rebuilding the web root leaves adjacent work and user inputs alone', async t => {
  const {checkWebOutput} = await import('./prepare.mjs');
  const root = scratch(t);
  const out = join(root, 'Web');
  mkdirSync(out);
  checkWebOutput(out);
  writeFileSync(join(out, 'untouched.txt'), 'user data');
  assert.throws(() => checkWebOutput(out), /generated web root/);
  symlinkSync(out, join(root, 'linked'));
  assert.throws(() => checkWebOutput(join(root, 'linked')), /generated web root/);
  writeFileSync(join(out, 'web-receipt.json'), JSON.stringify({files: {'worker.js': 'unknown'}}));
  assert.throws(() => checkWebOutput(out), /generated web root/);
});
