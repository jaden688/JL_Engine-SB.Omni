#!/usr/bin/env node
// Regression test: TOOLS tab filter (Live Tools Registry).
// Extracts the REAL renderToolsList/filterToolsList/escHtml from BYTE/src/ui.html
// and verifies: unfiltered render, case-insensitive name/description filtering,
// count labels, no-match behavior, re-render from stored data, and HTML escaping.
// Dependency-free: no frameworks, no network, no writes. Run from repo root:
//   node test/manual/test_tools_filter_regression.js
'use strict';
const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..', '..');
const UI = path.join(ROOT, 'BYTE', 'src', 'ui.html');
const src = fs.readFileSync(UI, 'utf8');

// --- extract inline script blocks ---
const blocks = [...src.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);
const block = blocks.find(b => b.includes('renderToolsList'));
if (!block) { console.error('FAIL: renderToolsList not found in any inline script block'); process.exit(1); }

// --- brace-balanced function extractor ---
function extractFn(code, name) {
  const start = code.indexOf('function ' + name + '(');
  if (start < 0) return null;
  let i = code.indexOf('{', start);
  if (i < 0) return null;
  let depth = 0;
  for (; i < code.length; i++) {
    if (code[i] === '{') depth++;
    else if (code[i] === '}') { depth--; if (depth === 0) return code.slice(start, i + 1); }
  }
  return null;
}

const escHtml = extractFn(block, 'escHtml');
const renderToolsList = extractFn(block, 'renderToolsList');
const filterToolsList = extractFn(block, 'filterToolsList');
const decl = block.slice(block.indexOf('let termToolsData=null;'), block.indexOf('let termToolsData=null;') + 'let termToolsData=null;'.length);
if (!escHtml || !renderToolsList || !filterToolsList || !decl) {
  console.error('FAIL: could not extract required functions from ui.html');
  process.exit(1);
}

// --- sandbox with stubs ---
function makeEl() { return { innerHTML: '', style: {}, value: '', scrollTop: 0, scrollHeight: 100 }; }
const els = {};
function $(id) { if (!els[id]) els[id] = makeEl(); return els[id]; }
function send() {}

const code = decl + '\n' + renderToolsList + '\n' + filterToolsList + '\n' +
  'return { renderToolsList, filterToolsList, getData: () => termToolsData };';
const factory = new Function('$', 'send', escHtml + '\n' + code);
const api = factory($, send);

let pass = 0, fail = 0;
function check(name, cond) {
  if (cond) { pass++; console.log('  PASS ' + name); }
  else { fail++; console.error('  FAIL ' + name); }
}

// --- fixture: hostile + normal tool names ---
const fixture = {
  live: ['read_file', 'webula_trace', 'run_shell', '<script>alert(1)</script>'],
  tools: [
    { name: 'read_file', description: 'Read a file from disk' },
    { name: 'webula_trace', description: 'Trace graph interaction paths' },
    { name: 'run_shell', description: 'Execute a shell command' },
    { name: '<img src=x onerror=alert(2)>', description: '<script>alert(3)</script>' }
  ],
  count: 4
};

// 1. Unfiltered render: everything present, hostile payloads escaped
api.renderToolsList(fixture);
let html = $('term-tools').innerHTML;
check('unfiltered shows all live tools', html.includes('read_file') && html.includes('webula_trace') && html.includes('run_shell'));
check('unfiltered shows all schema names', html.includes('Trace graph interaction paths'));
check('unfiltered count label', html.includes('LIVE TOOLS (4)'));
check('script payload escaped (no raw <script>)', !html.includes('<script>alert'));
check('img payload escaped (no raw <img)', !html.includes('<img src=x'));
check('escaped entities present', html.includes('&lt;script&gt;alert(1)&lt;/script&gt;') && html.includes('&lt;img src=x'));

// 2. Case-insensitive name filter
$('term-tools-filter').value = 'WEBULA';
api.filterToolsList();
html = $('term-tools').innerHTML;
check('name filter matches case-insensitively', html.includes('webula_trace') && !html.includes('run_shell'));
check('filtered count label', html.includes('LIVE TOOLS (1/4)'));

// 3. Description-only match
$('term-tools-filter').value = 'graph';
api.filterToolsList();
html = $('term-tools').innerHTML;
check('description filter matches', html.includes('webula_trace') && !html.includes('read_file'));

// 4. No matches
$('term-tools-filter').value = 'zzz_nothing';
api.filterToolsList();
html = $('term-tools').innerHTML;
check('no-match shows 0/4 label', html.includes('LIVE TOOLS (0/4)'));
check('no-match renders empty list', !html.includes('  \u2022 '));

// 5. Stored data survives re-render (filterToolsList uses last payload)
$('term-tools-filter').value = '';
api.filterToolsList();
html = $('term-tools').innerHTML;
check('clear filter restores full list', html.includes('LIVE TOOLS (4)') && html.includes('run_shell'));

// 6. Schema count label when filtering
$('term-tools-filter').value = 'shell';
api.filterToolsList();
html = $('term-tools').innerHTML;
check('schema filtered label', html.includes('SCHEMA DESCRIPTIONS (1/4)'));

console.log(`\nRESULT: ${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
