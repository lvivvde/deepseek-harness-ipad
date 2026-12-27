import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MODULES = Path(os.environ.get('HARNESS_TEST_MODULES', '/private/tmp/ipad-runtime-harness/node_modules'))
spec = importlib.util.spec_from_file_location('builder', ROOT / 'build-runtime.py')
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)

class ClientBridgeTests(unittest.TestCase):
    @unittest.skipUnless((MODULES / '@deepseek-ai/dsh-client-ui-sidebar-terminal').exists(), 'Pinned official client dependencies required')
    def test_bridge_calls_official_sidebar_and_cleans_up(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory)
            for package in ['dsh-client-ui-sidebar-terminal', 'dsh-client-ui-sidebar-browser']:
                shutil.copytree(MODULES / '@deepseek-ai' / package, target / 'node_modules/@deepseek-ai' / package)
            builder.patch_client_bridges(target)
            text = (target / 'node_modules/@deepseek-ai/dsh-client-ui-sidebar-browser/lib/client.js').read_text()
            seam = text.split("ctx.effect(() => {\n                const open = value =>", 1)[1].split("}, 'ipad.sidebar-preview');", 1)[0]
            script = """
                const assert = require('node:assert/strict');
                let dispose, opened;
                global.window = {}; global.document = {activeElement: {}};
                const ctx = {sidebarRight: {
                  commandTarget: () => ({paneId: 'live-pane'}),
                  openTab: (kind, options) => {opened = {kind, options};}
                }};
                dispose = (() => { const open = value =>""" + seam + """})();
                assert.equal(window.harnessOpenSidebarPreview('http://127.0.0.1:5173/'), true);
                assert.deepEqual(opened, {kind:'browser', options:{paneId:'live-pane', params:{url:'http://127.0.0.1:5173/'}}});
                assert.equal(window.harnessOpenSidebarPreview('https://example.com/'), false);
                ctx.sidebarRight.commandTarget = () => undefined;
                assert.equal(window.harnessOpenSidebarPreview('http://127.0.0.1:5173/'), false);
                dispose(); assert.equal(window.harnessOpenSidebarPreview, undefined);
            """
            subprocess.run(['node', '-e', script], check=True)

    def run_terminal(self, events):
        swift = (ROOT.parent / 'ios/HarnessApp/App/Sources/TerminalKeyRow.swift').read_text()
        bridge = swift.split('static let bridgeScript = """', 1)[1].split('"""', 1)[0]
        script = """
            const assert = require('node:assert/strict');
            const listeners = {}, inputs = [], states = [];
            const root = {harnessTerminalInput: data => inputs.push(data)};
            global.window = {webkit:{messageHandlers:{terminalState:{postMessage: state => states.push(state)}}}};
            global.document = {activeElement:{closest: () => root}, addEventListener:(name, fn) => {listeners[name] = fn;}};
        """ + bridge + events
        subprocess.run(['node', '-e', script], check=True)

    def test_terminal_control_consumes_one_keydown_or_beforeinput(self):
        self.run_terminal("""
            assert.equal(window.harnessSendTerminal('\\x1b[A'), true);
            const event = {
                key: 'c', data: 'c', inputType: 'insertText', cancelable: true,
                preventDefault() { this.prevented = true; },
                stopPropagation() { this.stopped = true; }
            };
            window.harnessStickyControl = true;
            listeners.keydown(event);
            assert.equal(event.prevented && event.stopped, true);
            assert.equal(window.harnessStickyControl, false);
            listeners.beforeinput({...event});
            assert.deepEqual(inputs, ['\\x1b[A', '\\x03']);
            window.harnessStickyControl = true;
            listeners.beforeinput({...event, data:'d'});
            assert.equal(inputs.at(-1), '\\x04');
            assert.equal(window.harnessStickyControl, false);
        """)

    def test_terminal_bridge_reports_editor_focus_without_reading_text(self):
        self.run_terminal("""
            const editor = (editable, textField) => ({
                closest: () => null, isContentEditable: editable, matches: () => textField,
                get value() { assert.fail('read input value'); },
                get textContent() { assert.fail('read editor text'); }
            });
            document.activeElement = editor(true, false);
            listeners.focusin();
            assert.equal(states.at(-1).editing, true);
            listeners.compositionstart();
            assert.equal(states.at(-1).composing, true);
            assert.equal(states.at(-1).editing, true);
            listeners.compositionend({data: '中', target: document.activeElement});
            assert.equal(states.at(-1).composing, false);
            document.activeElement = editor(false, true);
            listeners.focusin();
            assert.equal(states.at(-1).editing, true);
            document.activeElement = editor(false, false);
            listeners.focusout();
            process.once('beforeExit', () => {
                assert.equal(states.at(-1).editing, false);
                for (const state of states) {
                    assert.equal(state.focused, false);
                    assert.ok(Object.values(state).every(value => typeof value === 'boolean'));
                }
            });
        """)

    def test_terminal_auxiliary_input_preserves_ime_and_uses_actual_model_input(self):
        self.run_terminal("""
            window.harnessStickyControl = true;
            listeners.keydown({key:'n', keyCode:229, cancelable:true});
            listeners.compositionstart();
            assert.equal(window.harnessStickyControl, false);
            assert.equal(window.harnessSendTerminal('\\t'), false);
            listeners.beforeinput({data:'中', isComposing:true, cancelable:true, inputType:'insertText'});
            assert.equal(inputs.length, 0);
            listeners.compositionend({data:'中', target:document.activeElement});
            document.activeElement = {closest:() => null};
            assert.equal(window.harnessSendTerminal('/'), false);
        """)

    def test_terminal_prediction_ignores_only_redundant_empty_composition_end(self):
        self.run_terminal("""
            const end = data => {
                let delivered = true;
                listeners.compositionend({data, target:document.activeElement,
                    stopPropagation() { delivered = false; }});
                return delivered;
            };
            for (const letter of ['你', '好', '好']) {
                listeners.compositionstart();
                assert.equal(end(letter), true);
                assert.equal(end(''), false); // iPad prediction sends this after the real commit
            }
            listeners.compositionstart();
            assert.equal(end(''), true); // real cancellation
            document.activeElement = {closest:() => null};
            assert.equal(end(''), true); // chat editor
        """)
