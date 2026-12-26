// Builds the App's web root (ADR 0003) from fixed official packages: the official config
// and VFS image, a copy of the official Worker with the App bridge, and the official frontend.
// Installed packages are never modified; adaptations are made in scratch copies under build/app.
// Usage: node runtime/app/prepare.mjs [--harness DIR] [--worker-dependencies DIR] [--out DIR]
import {createRequire} from 'node:module';
import {spawnSync} from 'node:child_process';
import {cpSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, statSync, symlinkSync, writeFileSync} from 'node:fs';
import {dirname, join, relative, resolve} from 'node:path';
import {createHash} from 'node:crypto';
import {fileURLToPath, pathToFileURL} from 'node:url';

const source = dirname(fileURLToPath(import.meta.url));
const repo = resolve(source, '../..');
export const gitScripts = ['native-git-objects.js', 'native-git-match.js', 'native-git-xdiff.js', 'native-git.js'];

// The runtime's own module transform, which the official worker leaves to pack time, scoped for the
// Worker so plugins installed at runtime are lowered exactly as the image's packages were.
export function loweringSource(workerDependencies, runtime) {
  const index = readFileSync(join(runtime, 'index.js'), 'utf8');
  const start = index.indexOf('//#region src/compile/transform.ts');
  const end = index.indexOf('//#endregion', start);
  if (start < 0 || end < 0 || !index.slice(start, end).includes('function lowerModuleSource(')) throw new Error('runtime transform region not found');
  const acorn = readFileSync(join(workerDependencies, 'node_modules/acorn/dist/acorn.js'), 'utf8');
  return `const candidateLowerModuleSource = (() => {
const {parse} = (() => { const module = {exports: {}}; const exports = module.exports; const define = undefined;
${acorn}
return module.exports; })();
${index.slice(start, end)}
return lowerModuleSource;
})();`;
}
function replaceOnce(text, before, after, what) {
  if (text.split(before).length !== 2) throw new Error('Upstream anchor changed: ' + what);
  return text.replace(before, () => after);
}

// Only the HTTP provider needs these two Node facilities. Keep its URL checks, full
// answer-set validation (including NAT64), redirect policy and body decoder intact.
export function patchWebFetchProvider(source) {
  return replaceOnce(source, '\tresolve: resolvePublicAddresses,\n\trequest: requestPinned,',
    '\tresolve: (host, signal) => resolvePublicAddresses(host, signal, globalThis.candidateWebLookup).catch(globalThis.candidateWebFailure),\n' +
    '\trequest: (...args) => globalThis.candidateWebGet(...args),', 'WebFetch transport');
}

// The official Worker plus the App hooks; each anchor must occur exactly once.
export function patchWorker(worker, bridge) {
  // The bridge's terminal output is the bundle's own stream PassThrough, as the official handle's is.
  if (worker.split('const { Duplex, PassThrough, Readable,').length !== 2) throw new Error('Upstream anchor changed: stream PassThrough');
  // Restore the home and turn on native project routes before the tree boots and attaches sessions.
  worker = replaceOnce(worker, 'setActiveVfs(mounted);', 'await self.candidateRestore?.(mounted);\nsetActiveVfs(mounted);', 'restore');
  // Install once the tree is active, before the tunnel serves the page; a failure fails the start.
  worker = replaceOnce(worker, 'context = ctx;', 'context = ctx;\nawait self.candidateInstall?.(ctx, loader, mounted);', 'install');
  // Every node:fs/promises member asks the candidate route first (inert until the restore hook runs);
  // copyFile, which the Worker does not ship, copies VFS bytes for the snapshot plugin.
  worker = replaceOnce(worker, '\twatch: watchAsync,\n\tconstants: constants$3\n};', `\twatch: watchAsync,\n\tconstants: constants$3\n};
promises.copyFile = async (source, destination, mode = 0) => {
  if ((mode & 1) && existsSync(destination)) {
    const error = new Error(\`EEXIST: file already exists, copyfile '\${asPath(source)}' -> '\${asPath(destination)}'\`);
    error.code = 'EEXIST';
    throw error;
  }
  writeFileSync(destination, readFileSync(source));
};
for (const name of Object.keys(promises)) {
  const base = promises[name];
  if (typeof base === 'function') promises[name] = (...args) => self.candidateFsRoute ? self.candidateFsRoute(name, args, base) : base(...args);
}`, 'fs/promises');
  // The plugin profile's package.json is the install record (#23); keep it across boots instead of
  // resetting it to an empty bundle list.
  worker = replaceOnce(worker, 'vfs.seed(join$1(dir, "package.json"), ',
    'if (!vfs.existsSync(join$1(dir, "package.json"))) vfs.seed(join$1(dir, "package.json"), ', 'profile package.json seed');
  // The web preview anchors the installation at the profile's own package.json, so every installed
  // plugin counts as supplied by the installation and none can be uninstalled. Anchor it at an empty
  // installation manifest as native dsh does; bundle lookup still falls back to the profile (#23).
  worker = replaceOnce(worker, '\t\tinstallAnchor: join$1(dir, "package.json"),',
    '\t\tinstallAnchor: join$1(root, "config", "candidate-installation.json"),', 'install anchor');
  worker = replaceOnce(worker, '\tvfs.seed(join$1(dir, "cordis.yml"), "[]\\n");',
    '\tvfs.seed(join$1(dir, "cordis.yml"), "[]\\n");\n\tvfs.seed(join$1(root, "config", "candidate-installation.json"), "{\\"private\\":true}\\n");', 'install anchor seed');
  // The official plugin manager runs pnpm through execa, which the Worker leaves unimplemented (#23).
  worker = replaceOnce(worker, 'const execa = notImplementedFail("execa", "execa");',
    'const execa = (...args) => candidateExeca(...args);', 'execa');
  // Installed plugins live in the profile's node_modules; bare imports from inside the home resolve
  // Node-style up its node_modules directories before the image's own (#23).
  worker = replaceOnce(worker, 'const packageDirectory = join$1(this.root, "node_modules", packageName);',
    'const packageDirectory = candidateModulePaths(fromDirectory).map(dir => join$1(dir, packageName)).find(dir => this.vfs.existsSync(join$1(dir, "package.json"))) ?? join$1(this.root, "node_modules", packageName);', 'home module resolution');
  worker = replaceOnce(worker, 'return [join$1(this.root, "node_modules")];',
    'return [...candidateModulePaths(fromDirectory), join$1(this.root, "node_modules")];', 'home module paths');
  // ... and awaits its exit through node:events once, which the Worker's events subset lacks.
  worker = replaceOnce(worker, '\tEventEmitter: () => EventEmitter,\n\t__esModule: () => true,',
    '\tEventEmitter: () => EventEmitter,\n\tonce: () => candidateEventsOnce,\n\t__esModule: () => true,', 'events once');
  worker = replaceOnce(worker, 'var events_default = { EventEmitter };', 'var events_default = { EventEmitter, once: candidateEventsOnce };', 'events default once');
  worker = replaceOnce(worker, '\tcp: () => cp$1,', '\tcp: () => cp$1,\n\tcopyFile: () => promises.copyFile,', 'fs/promises copyFile');
  // Candidate frames never reach the official tunnel, which fails the Worker on a frame it does not know.
  // WebKit lacks the disposal symbols the compiled resource-management helper names; they only name methods.
  return `self.addEventListener('message', event => {
  if (event.data?.t === 'candidate-native-reply') { event.stopImmediatePropagation(); self.candidateNativeReply?.(event.data); }
  if (event.data?.t === 'candidate-save') { event.stopImmediatePropagation(); self.candidateSave?.().catch(error => self.postMessage({t: 'candidate-log', event: 'checkpoint-failed', code: error.code ?? String(error)})); }
  if (event.data?.t === 'candidate-project') { event.stopImmediatePropagation(); self.candidateProjectOpened?.(event.data.project); }
});
for (const key of ['dispose', 'asyncDispose']) {
  if (!Symbol[key]) Object.defineProperty(Symbol, key, {value: Symbol('Symbol.' + key)});
}
` + worker + '\n' + bridge;
}

// The official terminal pane, with a seam the App's key row writes through (#23): Esc, Tab, Ctrl and the
// arrows reach the terminal's own model exactly as typed input does, and only while it is writable.
export function patchTerminalClient(client) {
  client = replaceOnce(client, 'xterm.open(node);',
    'xterm.open(node);\n\t\t\t\txterm.element.harnessTerminalInput = data => { if (current.current.state.writable) model.write(data); };', 'terminal input');
  return replaceOnce(client, 'xterm.dispose();', 'delete xterm.element.harnessTerminalInput;\n\t\t\t\t\txterm.dispose();', 'terminal dispose');
}

// The registry dates a workspace when it is registered. Background opens
// therefore look newer than real conversations on the next cold launch.
// Preserve the client's saved selection and its own recency/tie-breaking rules.
function startupWorkspace(items, sessions, recentWorkspace) {
  const initial = items.find(item => item.path === globalThis.candidateInitialWorkspace);
  if (!initial) return recentWorkspace(items, sessions);
  const used = items.filter(item => item.sessionIds.some(id => sessions[id] !== undefined));
  return used.length ? recentWorkspace(used, sessions) : initial.workspaceId;
}

export function patchWorkspaceClient(client) {
  return replaceOnce(client,
    'let target = workspace?.workspaceId ?? recentWorkspace(workspaces.items, sessions.byId);',
    'let target = workspace?.workspaceId ?? (' + startupWorkspace.toString()
      + ')(workspaces.items, sessions.byId, recentWorkspace);', 'workspace startup selection');
}

// Injected into the official editor's root listener. setDraft is the same synchronous Lexical
// operation as a restored draft. No synthetic keyboard events, clipboard, send or DOM writes.
export function acceptNativeDraft(runtime, root, text) {
  const {editor} = runtime;
  if (editor.getRootElement() !== root || !editor.isEditable()) return 'unavailable';
  if (editor.isComposing()) return 'busy';
  if (typeof text !== 'string' || !text || /[\uE100-\uE11D\uFFFC]/u.test(text)) return 'unsupported';
  const current = runtime.projection.clipboardText;
  if (current === text) return 'accepted';
  if (current !== '') return 'occupied';
  runtime.setDraft(text);
  return runtime.projection.clipboardText === text ? 'accepted' : 'unconfirmed';
}

export function patchComposerClient(client) {
  // Mirror only the conversation's plain-text projection. The official store
  // still owns the live draft and clears it on a committed send.
  client = replaceOnce(client,
    'bindDraftMirror: (write) => inputHub.shell(sessionId).bindMirror(write),',
    `bindDraftMirror: (write) => inputHub.shell(sessionId).bindMirror((text) => {
      write(text);
      try {
        // Avoid copying a large paste across WebKit. Swift checks the exact UTF-8 size.
        globalThis.webkit?.messageHandlers?.workbenchDraft?.postMessage(
          text.length > 65536 ? {session: sessionId, tooLarge: true} : {session: sessionId, text});
      } catch { /* The optional handler can disappear as the user disables backup. */ }
    }),`, 'workbench draft mirror');
  const anchor = 'const unregister = Eu(O$1(this.editor), this.editor.registerCommand(Mn$1,';
  return replaceOnce(client, anchor,
    'const unregister = Eu(O$1(this.editor), this.editor.registerRootListener((root, prev) => {\n'
    + '\t\t\t\t\tif (prev) delete prev.harnessDraft;\n'
    + '\t\t\t\t\tif (root) root.harnessDraft = text => (' + acceptNativeDraft.toString() + ')(this, root, text);\n'
    + '\t\t\t\t}), this.editor.registerCommand(Mn$1,', 'native composer');
}

// Both views normally replace all AUTH messages with "invalid key". A fresh app
// process has no key at all. Localize its fixed marker without showing provider text.
export function patchModelKeyHint(client, view) {
  const [prefix, message] = view === 'chat' ? ['message.failure', 'message'] : ['details.failure', 'request.error'];
  const auth = prefix + '.auth', required = prefix + '.keyRequired';
  // displayFailure runs before the localized renderer. Preserve only a fixed
  // local reason, never the contents of the authentication response.
  const redaction = 'if (code === "AUTH") return {\n\t\t\t\tcode,\n\t\t\t\tmessage: ';
  client = replaceOnce(client, redaction + '""',
    redaction + 'typeof record.message === "string" && record.message.startsWith("MODEL_KEY_REQUIRED:") ? "MODEL_KEY_REQUIRED" : ""',
    view + ' authentication redaction');
  client = replaceOnce(client, `t("${auth}")`,
    `t(${message} === "MODEL_KEY_REQUIRED" ? "${required}" : "${auth}")`, view + ' authentication');
  // The trajectory inspector has a narrow, single-line value column.
  for (const [original, chat, summary] of [
    ['API 密钥无效', '请在「设置 → 模型」中填写 API Key。重启应用后需要重新填写。', '未填密钥（设置 → 模型）'],
    ['API key is invalid', 'Set API key in Settings → Models. Re-enter it after restarting the app.', 'Set key in Settings → Models'],
  ]) {
    const hint = view === 'chat' ? chat : summary;
    const entry = `"${auth}": "${original}"`;
    client = replaceOnce(client, entry, `${entry},\n\t\t\t"${required}": "${hint}"`, view + ' API key hint');
  }
  return client;
}

// Shiki's eager timer compiles three sample grammars even on an empty workspace. Keep
// its existing lazy singleton and every real renderer, including dynamic language loads.
export function patchFrontend(entry) {
  entry = replaceOnce(entry, 'setTimeout(()=>{gr()},0).unref?.();', '', 'syntax warmup timer');
  return replaceOnce(entry,
    'for(const n of Gk)e.codeToTokens(n.code,{lang:n.lang,theme:"css-variables",tokenizeTimeLimit:0});',
    '', 'syntax sample warmup');
}

// The release page needs the JavaScript, not a second tunnel request and an inlined
// base64 copy of a development source map. Preserve the original script bytes.
export function patchClient(client) {
  return replaceOnce(client, 'const source = await localizeSourceMap(await response.text(), url, this.fetch);',
    'const source = await response.blob();', 'bundle source map');
}

// The Worker's Buffer shim converts megabytes of script in JavaScript. Keep the
// registry's resource order, debug directives and on-demand plugin routes intact.
export function patchClientModules(client) {
  // Buffer retains a leading BOM and replaces malformed sequences differently
  // from TextDecoder. Let the original decoder handle invalid plugin bytes.
  const prepare = 'function prepareSource(resource) {\n\t';
  client = replaceOnce(client, prepare + 'let source = resource.bundle.toString("utf8");',
    prepare + 'let source;\n\ttry {\n'
    + '\t\tsource = new TextDecoder("utf-8", {fatal: true, ignoreBOM: true}).decode(resource.bundle);\n'
    + '\t} catch {\n\t\tsource = resource.bundle.toString("utf8");\n\t}', 'client modules prepareSource');
  const combo = 'function comboScript(input, sourceMapUrl) {\n\t';
  const script = 'sourceMapUrl === void 0 ? input : `${input}//# sourceMappingURL=${sourceMapUrl}\\n`';
  return replaceOnce(client, combo + 'return Buffer.from(' + script + ');',
    combo + 'const bytes = new TextEncoder().encode(' + script + ');\n'
    + '\treturn Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);', 'client modules comboScript');
}

// The official frontend page; the connector runs first so the transport exists before the entry boots.
export function candidateIndex(html) {
  if (html.includes('importmap')) throw new Error('Upstream anchor changed: index importmap');
  return replaceOnce(html, '<script type="module" crossorigin src="./assets/index-',
    '<script type="importmap">{"imports":{"@deepseek-ai/dsh-client-web/injections":"./apply-injections.js"}}</script>\n'
    + '    <script type="module" src="./connector.js"></script>\n'
    + '    <script type="module" crossorigin src="./assets/index-', 'index entry');
}

const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
function files(directory, base = directory) {
  return readdirSync(directory).sort().flatMap(name => {
    const path = join(directory, name);
    return statSync(path).isDirectory() ? files(path, base) : [relative(base, path)];
  });
}

// The terminal controller (dsh-api-terminal-controller, createLazyRequire) loads xterm lazily, which the
// packer's sweep cannot see, so its entries name them beside the packer's own seeds. Those seeds
// (IMAGE_ENTRY_SEEDS) are not exported; the build fails if the packer's copy no longer matches this one.
const lazyModules = ['@xterm/headless', '@xterm/addon-serialize'];
const imageSeeds = ['@deepseek-ai/dsh-app-boot', '@deepseek-ai/dsh-cmdline', '@deepseek-ai/cordis',
  '@deepseek-ai/cordis-plugin-include', 'js-yaml'];
const seedsLiteral = 'const IMAGE_ENTRY_SEEDS = [\n' + imageSeeds.map(name => `\t"${name}"`).join(',\n') + '\n];';

function checkImageSeeds(packer) {
  const lib = join(packer, 'lib');
  const found = readdirSync(lib).filter(name => name.endsWith('.js'))
    .some(name => readFileSync(join(lib, name), 'utf8').includes(seedsLiteral));
  if (!found) throw new Error('Upstream anchor changed: packer IMAGE_ENTRY_SEEDS');
}

// Never clear a caller's directory before verifying that it is our own previous, intact web root.
export function checkWebOutput(out) {
  const info = lstatSync(out, {throwIfNoEntry: false});
  if (!info) return;
  const refused = new Error('Use an empty directory or a generated web root');
  if (!info.isDirectory()) throw refused;
  if (!readdirSync(out).length) return;
  const receipt = join(out, 'web-receipt.json');
  if (!lstatSync(receipt, {throwIfNoEntry: false})?.isFile()) throw refused;
  const expected = JSON.parse(readFileSync(receipt, 'utf8')).files;
  if (!expected?.['worker.js'] || !expected?.['index.html']) throw refused;
  const pending = new Set([...Object.keys(expected), 'web-receipt.json']);
  function check(folder) {
    for (const item of readdirSync(folder, {withFileTypes: true})) {
      const file = join(folder, item.name);
      const path = relative(out, file);
      if (item.isDirectory() && [...pending].some(p => p.startsWith(path + '/'))) check(file);
      else if (!item.isFile() || !pending.delete(path) || (file !== receipt && sha256(readFileSync(file)) !== expected[path])) {
        throw refused;
      }
    }
  }
  check(out);
  if (pending.size) throw refused;
}

function main() {
  const option = (name, fallback) => {
    const index = process.argv.indexOf(name);
    return resolve(index < 0 ? fallback : process.argv[index + 1]);
  };
  const harness = option('--harness', join(repo, 'build/test-dependencies/harness'));
  const workerDependencies = option('--worker-dependencies', join(repo, 'build/worker-dependencies'));
  const out = option('--out', join(repo, 'build/app/Web'));
  checkWebOutput(out);
  mkdirSync(dirname(out), {recursive: true});
  const scratch = mkdtempSync(join(dirname(out), '.harness-web-'));
  try {
    const next = join(scratch, 'Web');
    mkdirSync(next);
    const receipt = generate(harness, workerDependencies, scratch, next);
    checkWebOutput(next);
    checkWebOutput(out);
    rmSync(out, {recursive: true, force: true});
    renameSync(next, out);
    console.log(JSON.stringify({out: relative(repo, out), files: Object.keys(receipt.files).length, packages: receipt.packages}));
  } finally {
    rmSync(scratch, {recursive: true, force: true});
  }
}

function generate(harness, workerDependencies, scratch, out) {

  // The official config, composed by the official CLI in a scratch home: no user profile or credentials.
  const dumped = spawnSync('node', [join(harness, 'node_modules/@deepseek-ai/dsh/lib/bin.js'), '--profile', 'web', '--dump-config'],
    {cwd: repo, env: {...process.env, DSH_HOME: join(scratch, 'dsh-home')}, timeout: 60000, encoding: 'utf8', maxBuffer: 64 << 20});
  writeFileSync(join(dirname(scratch), 'config-private.log'), dumped.stderr ?? '');
  if (dumped.status !== 0) throw new Error('official config dump failed');
  const config = dumped.stdout;

  // The packer derives sourceURL labels relative to resolveFrom. Stage edited
  // packages at their original paths and link only their unmodified siblings.
  const modules = join(scratch, 'node_modules');
  const clients = [
    ['dsh-client-modules', 'index.js', patchClientModules],
    ['dsh-client-ui-workspace', 'client.js', patchWorkspaceClient],
  ];
  for (const [folder, except] of [['', ['@deepseek-ai']], ['@deepseek-ai', clients.map(([name]) => name)]]) {
    const installed = join(harness, 'node_modules', folder);
    const staged = join(modules, folder);
    mkdirSync(staged);
    for (const name of readdirSync(installed)) {
      if (!except.includes(name)) symlinkSync(join(installed, name), join(staged, name));
    }
  }
  for (const [name, script, patch] of clients) {
    const copy = join(modules, '@deepseek-ai', name);
    cpSync(join(harness, 'node_modules/@deepseek-ai', name), copy, {recursive: true, dereference: true});
    const entry = join(copy, 'lib', script);
    writeFileSync(entry, patch(readFileSync(entry, 'utf8')));
  }
  const workspaces = new Map();
  for (const name of readdirSync(join(modules, '@deepseek-ai'))) {
    const directory = join(modules, '@deepseek-ai', name);
    workspaces.set(JSON.parse(readFileSync(join(directory, 'package.json'), 'utf8')).name, directory);
  }
  // The Worker lowering cannot evaluate Zod's cyclic ESM tree; select its published CJS flavor.
  const zod = join(scratch, 'zod');
  cpSync(join(harness, 'node_modules/zod'), zod, {recursive: true});
  const zodManifest = JSON.parse(readFileSync(join(zod, 'package.json'), 'utf8'));
  const preferCjs = value => {
    if (!value || typeof value !== 'object') return;
    if (value.import && value.require) value.import = value.require;
    for (const child of Object.values(value)) preferCjs(child);
  };
  preferCjs(zodManifest.exports);
  writeFileSync(join(zod, 'package.json'), JSON.stringify(zodManifest, null, 2) + '\n');
  workspaces.set('zod', zod);
  // WebKit prints intrinsic constructors differently; compare against the realm's own spelling.
  for (const name of ['dsh-tools', 'dsh-cordis-host-runner']) {
    const copy = join(scratch, name);
    cpSync(join(harness, 'node_modules/@deepseek-ai', name), copy, {recursive: true});
    const entry = join(copy, 'lib/index.js');
    writeFileSync(entry, replaceOnce(readFileSync(entry, 'utf8'),
      'Function.prototype.toString.call(constructor) === `function ${name}() { [native code] }`',
      'Function.prototype.toString.call(constructor) === Function.prototype.toString.call(name === "Array" ? Array : Object)', name));
    workspaces.set('@deepseek-ai/' + name, copy);
  }
  // Plugin metadata asks Cordis for Node's internal resolver, which the Worker has none of by design.
  // Its hoisted dependencies resolve upward from the scratch copy as they do from the harness tree.
  const appBoot = join(scratch, 'dsh-app-boot');
  cpSync(join(harness, 'node_modules/@deepseek-ai/dsh-app-boot'), appBoot, {recursive: true});
  const appBootEntry = join(appBoot, 'lib/index.js');
  writeFileSync(appBootEntry, replaceOnce(readFileSync(appBootEntry, 'utf8'),
    '\tif (loader === void 0) throw new Error("Plugin metadata requires the Node module resolver");',
    '\tif (loader === void 0 && typeof globalThis.candidateResolveResource === "function") return fileURLToPath(globalThis.candidateResolveResource(specifier, parentURL));\n\tif (loader === void 0) throw new Error("Plugin metadata requires the Node module resolver");', 'dsh-app-boot'));
  workspaces.set('@deepseek-ai/dsh-app-boot', appBoot);
  const webFetch = join(scratch, 'dsh-web-fetch-http');
  cpSync(join(harness, 'node_modules/@deepseek-ai/dsh-web-fetch-http'), webFetch, {recursive: true});
  const webFetchEntry = join(webFetch, 'lib/index.js');
  writeFileSync(webFetchEntry, patchWebFetchProvider(readFileSync(webFetchEntry, 'utf8')));
  workspaces.set('@deepseek-ai/dsh-web-fetch-http', webFetch);
  const terminal = join(scratch, 'dsh-client-ui-sidebar-terminal');
  cpSync(join(harness, 'node_modules/@deepseek-ai/dsh-client-ui-sidebar-terminal'), terminal, {recursive: true});
  const terminalEntry = join(terminal, 'lib/client.terminal.js');
  writeFileSync(terminalEntry, patchTerminalClient(readFileSync(terminalEntry, 'utf8')));
  workspaces.set('@deepseek-ai/dsh-client-ui-sidebar-terminal', terminal);
  const conversation = join(scratch, 'dsh-client-ui-conversation');
  cpSync(join(harness, 'node_modules/@deepseek-ai/dsh-client-ui-conversation'), conversation, {recursive: true});
  const composerEntry = join(conversation, 'lib/client.js');
  writeFileSync(composerEntry, patchComposerClient(readFileSync(composerEntry, 'utf8')));
  workspaces.set('@deepseek-ai/dsh-client-ui-conversation', conversation);
  for (const view of ['chat', 'trajectory']) {
    const name = 'dsh-client-ui-' + view;
    const copy = join(scratch, name);
    cpSync(join(harness, 'node_modules/@deepseek-ai', name), copy, {recursive: true});
    const entry = join(copy, 'lib/client.js');
    writeFileSync(entry, patchModelKeyHint(readFileSync(entry, 'utf8'), view));
    workspaces.set('@deepseek-ai/' + name, copy);
  }
  checkImageSeeds(join(workerDependencies, 'node_modules/@deepseek-ai/dsh-experimental-webworker-packer'));
  const {packVfsImage} = createRequire(join(workerDependencies, 'package.json'))('@deepseek-ai/dsh-experimental-webworker-packer');
  const packed = packVfsImage({config, profile: 'web', workspaces, resolveFrom: scratch,
    entries: [...imageSeeds, ...lazyModules]});
  if (packed.missing.length) throw new Error('packer reports missing packages: ' + packed.missing.join(', '));
  for (const name of lazyModules) {
    const manifest = packed.files[`node_modules/${name}/package.json`];
    const entry = manifest && JSON.parse(new TextDecoder().decode(manifest)).main;
    if (!entry || !packed.files[`node_modules/${name}/${entry}`]) throw new Error(`vfs image lacks ${name}`);
  }
  writeFileSync(join(out, 'vfs-image.tar.gz'), packed.image);

  const runtime = join(workerDependencies, 'node_modules/@deepseek-ai/dsh-experimental-webworker-runtime/lib');
  writeFileSync(join(out, 'worker.js'), patchWorker(readFileSync(join(runtime, 'worker.js'), 'utf8'),
    [loweringSource(workerDependencies, runtime),
      ...['worker-bridge.js', 'worker-pnpm.js', 'session-recovery.js'].map(name => readFileSync(join(source, name), 'utf8'))].join('\n')));
  writeFileSync(join(out, 'client.js'), patchClient(readFileSync(join(runtime, 'client.js'), 'utf8')));
  cpSync(join(workerDependencies, 'node_modules/@deepseek-ai/dsh-client-web/lib/apply-injections.js'), join(out, 'apply-injections.js'));
  cpSync(join(source, 'connector.js'), join(out, 'connector.js'));
  const dist = join(harness, 'node_modules/@deepseek-ai/dsh-web-frontend/dist');
  for (const name of readdirSync(dist)) if (name !== 'index.html') cpSync(join(dist, name), join(out, name), {recursive: true});
  const assets = join(out, 'assets');
  const entries = readdirSync(assets).filter(name => /^index-[\w-]+\.js$/.test(name));
  if (entries.length !== 1) throw new Error('Upstream anchor changed: frontend entry');
  const entry = join(assets, entries[0]);
  writeFileSync(entry, patchFrontend(readFileSync(entry, 'utf8')));
  writeFileSync(join(out, 'index.html'), candidateIndex(readFileSync(join(dist, 'index.html'), 'utf8')));
  // Native git runs in the App's JavaScriptCore, not in the Worker; the App loads these from the bundle.
  const git = join(repo, 'runtime/native-git');
  for (const name of gitScripts) cpSync(join(git, name), join(out, name));

  const version = path => JSON.parse(readFileSync(path, 'utf8')).version;
  const receipt = {
    harnessVersion: version(join(harness, 'node_modules/@deepseek-ai/dsh/package.json')),
    runtimeVersion: version(join(runtime, '../package.json')), nodeVersion: process.version,
    configSha256: sha256(config), harnessLockSha256: sha256(readFileSync(join(harness, 'package-lock.json'))),
    contract: packed.contract, packages: packed.packages.size,
    // Every change to the official code, listed (distribution-components.md section 3).
    adaptations: JSON.parse(readFileSync(join(source, 'web-adaptations.json'), 'utf8')),
    unresolvedExternalRequests: packed.unresolvedExternalRequests,
    files: Object.fromEntries(files(out).map(path => [path, sha256(readFileSync(join(out, path)))])),
  };
  writeFileSync(join(out, 'web-receipt.json'), JSON.stringify(receipt, null, 2) + '\n');
  return receipt;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) main();
