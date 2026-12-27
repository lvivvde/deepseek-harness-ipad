// App page connector (#17, ADR 0003). Loaded by index.html before the official entry, so the
// transport global exists before any bundle runs. It starts the fixed official Worker and relays the
// bridge's native calls to Swift; candidate frames never reach the official tunnel, which fails the
// Worker on a frame it does not know.
import {connectWorkerHost} from './client.js';

const worker = new Worker('./worker.js', {type: 'module'});
const handlers = window.webkit.messageHandlers;
// A read-only placeholder appears before the real editor during cold startup.
const composer = '[data-composer-input][contenteditable="true"][data-lexical-editor="true"]';
window.candidateWriteDraft = text => {
  const root = document.querySelector(composer);
  // A first-run dialog temporarily sets inert on the whole page. Keep that dialog intact.
  // The session's editor still validates its own editability and existing draft.
  if (typeof root?.harnessDraft !== 'function') return 'unavailable';
  return root.harnessDraft(text);
};
// The installed event only covers the Worker. Wait for a real conversation surface and
// a paint opportunity before switching away from the native launch view.
function watchComposer() {
  let scheduled = false;
  const observer = new MutationObserver(check);
  function check() {
    if (scheduled || !document.querySelector(composer)) return;
    scheduled = true;
    requestAnimationFrame(() => requestAnimationFrame(() => {
      if (!document.querySelector(composer)) { scheduled = false; return; }
      observer.disconnect();
      handlers.log.postMessage({event: 'workbench-ready'});
    }));
  }
  observer.observe(document, {
    childList: true, subtree: true, attributes: true, attributeFilter: ['contenteditable', 'data-lexical-editor'],
  });
  check();
}
worker.addEventListener('message', event => {
  const data = event.data;
  if (data?.t === 'candidate-native') {
    event.stopImmediatePropagation();
    // A reply handler: Swift answers each body with one JSON string.
    handlers.native.postMessage(data.body).then(
      text => {
        const result = JSON.parse(text);
        // The Worker reads the catalog before serving the page. Share only the
        // first open virtual mount, once, without another call or persistent state.
        if (data.body.operation === 'projects') {
          try {
            const {initialMount, projects} = result;
            if (!Object.hasOwn(window, 'candidateInitialWorkspace') && initialMount?.startsWith('/dsh/workspace/')
              && projects.some(item => item.open && item.mount === initialMount)) {
              Object.defineProperty(window, 'candidateInitialWorkspace', {value: initialMount});
            }
          } catch { /* The optional hint must never block the Worker's catalog reply. */ }
        }
        worker.postMessage({t: 'candidate-native-reply', id: data.id, result});
      },
      error => worker.postMessage({t: 'candidate-native-reply', id: data.id, error: String(error?.message ?? error)}));
  } else if (data?.t === 'candidate-log') {
    event.stopImmediatePropagation();
    const {t, ...entry} = data;
    handlers.log.postMessage(entry);
    if (entry.event === 'installed') watchComposer();
  }
});
worker.addEventListener('error', event => handlers.log.postMessage({event: 'worker-error', message: String(event.message)}));
// Swift calls this when the user opens another project natively; the Worker registers it as a workspace.
window.candidateProjectOpened = project => worker.postMessage({t: 'candidate-project', project});
connectWorkerHost(worker).catch(error => handlers.log.postMessage({event: 'connect-failed', message: String(error?.message ?? error)}));

// Manual retry and lifecycle attempts share the same serial save path as official session flush.
window.candidateSave = () => worker.postMessage({t: 'candidate-save'});
window.addEventListener('pagehide', window.candidateSave);
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') window.candidateSave(); });
