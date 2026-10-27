#!/usr/bin/env node
/*
 * test_webula_trace_regression.js — dependency-free regression test for the
 * Webula graph trace feature in BYTE/src/ui.html.
 *
 * Extracts the REAL webulaTraceFrom / webulaTogglePulse functions from the
 * live source and verifies:
 *   1. BFS trace follows only the connected component (unrelated nodes excluded)
 *   2. Isolated nodes trace cleanly (1 node, 0 edges)
 *   3. Auto-arm click flow (pulse off -> click node) calls the trace exactly ONCE
 *   4. Source-level: webulaSelectNode / webulaInspectLink each contain exactly
 *      one webulaTraceFrom call (no duplicate trace)
 *
 * Run: node test/manual/test_webula_trace_regression.js
 * No dependencies. No network. No filesystem writes.
 */
'use strict';
const fs = require('fs');
const path = require('path');

const UI = path.join(__dirname, '..', '..', 'BYTE', 'src', 'ui.html');
const src = fs.readFileSync(UI, 'utf8');

let failures = 0;
function check(name, cond, detail) {
  if (cond) { console.log('  PASS  ' + name); }
  else { failures++; console.log('  FAIL  ' + name + (detail ? ' -- ' + detail : '')); }
}

// ---- extraction: pull the REAL function source out of ui.html ----
function extractFunction(name) {
  const marker = 'function ' + name + '(';
  const start = src.indexOf(marker);
  if (start < 0) throw new Error('function ' + name + ' not found in ' + UI);
  const end = src.indexOf('\nfunction ', start + 1);
  if (end < 0) throw new Error('cannot find end of ' + name);
  return src.slice(start, end);
}

const traceFromSrc = extractFunction('webulaTraceFrom');
const togglePulseSrc = extractFunction('webulaTogglePulse');

// ---- sandbox runner: stubs + extracted code + tail in a fresh scope ----
function runCase(links, tail) {
  const pre = `
    var LINKS = ${JSON.stringify(links)};
    var TRACE_CANCEL_CALLS = 0, TRACE_MESSAGE_CALLS = 0, EMIT_CALLS = 0;
    var webulaPulseArmed = false;
    var webulaPulseRun = 0;
    var webulaTraceNodes = new Set();
    var webulaTraceEdges = new Set();
    var webulaLastTrace = null;
    var webulaPulseTimers = [];
    var webulaSelectedNode = null;
    var webulaKindColors = { tree:[255,255,255], binds:[255,0,255], feeds:[0,255,255],
      related:[255,255,0], calls:[0,255,0], manual_dep:[255,128,0] };
    var webulaGraph = {
      graphData: function(){ return { links: LINKS }; },
      linkDirectionalParticleColor: function(){},
      linkDirectionalParticleWidth: function(){},
      linkDirectionalParticleSpeed: function(){},
      emitParticle: function(){ EMIT_CALLS++; }
    };
    function webulaTraceCancel(){ webulaPulseRun++; TRACE_CANCEL_CALLS++; }
    function webulaTraceMessage(m){ TRACE_MESSAGE_CALLS++; }
    function webulaTraceHighlight(){}
    function $(id){ return null; }
    var setTimeout = function(fn){ fn(); return 0; };
    var clearTimeout = function(){};
    if(typeof console.warn !== 'function') console.warn = console.log;
  `;
  const body = pre + '\n' + traceFromSrc + '\n' + togglePulseSrc + '\n' + tail + `
    return { TRACE_CANCEL_CALLS, TRACE_MESSAGE_CALLS, EMIT_CALLS,
      webulaTraceNodes, webulaTraceEdges, webulaLastTrace, webulaPulseArmed, webulaSelectedNode };
  `;
  return new Function(body)();
}

console.log('webula trace regression -- real functions extracted from ' + UI);
console.log('  webulaTraceFrom: ' + traceFromSrc.length + ' chars, webulaTogglePulse: ' + togglePulseSrc.length + ' chars\n');

// ---- Case 1: BFS follows only the connected component ----
console.log('Case 1: connected-component BFS');
{
  const links = [
    { source: 'a', target: 'b', kind: 'calls' },
    { source: 'b', target: 'c', kind: 'calls' },
    { source: 'd', target: 'e', kind: 'calls' }   // unrelated component
  ];
  const r = runCase(links, `
    webulaPulseArmed = true;
    webulaTraceFrom({ id: 'a' });
  `);
  check('a,b,c traced', r.webulaTraceNodes.has('a') && r.webulaTraceNodes.has('b') && r.webulaTraceNodes.has('c'));
  check('unrelated d,e excluded', !r.webulaTraceNodes.has('d') && !r.webulaTraceNodes.has('e'));
  check('2 edges traced', r.webulaTraceEdges.size === 2, 'got ' + r.webulaTraceEdges.size);
  check('lastTrace 3 nodes / 2 edges', r.webulaLastTrace && r.webulaLastTrace.nodes === 3 && r.webulaLastTrace.edges === 2);
  check('particles emitted along path', r.EMIT_CALLS > 0, 'got ' + r.EMIT_CALLS);
}

// ---- Case 2: isolated node ----
console.log('Case 2: isolated node');
{
  const links = [{ source: 'a', target: 'b', kind: 'calls' }];
  const r = runCase(links, `
    webulaPulseArmed = true;
    webulaTraceFrom({ id: 'c' });
  `);
  check('only c traced', r.webulaTraceNodes.size === 1 && r.webulaTraceNodes.has('c'));
  check('0 edges', r.webulaTraceEdges.size === 0);
  check('lastTrace 1 node / 0 edges', r.webulaLastTrace && r.webulaLastTrace.nodes === 1 && r.webulaLastTrace.edges === 0);
}

// ---- Case 3: auto-arm click flow calls trace exactly once ----
console.log('Case 3: auto-arm click flow (pulse off -> click node)');
{
  const links = [
    { source: 'a', target: 'b', kind: 'calls' },
    { source: 'b', target: 'c', kind: 'calls' }
  ];
  // Mirrors the patched webulaSelectNode flow exactly.
  const r = runCase(links, `
    webulaSelectedNode = { id: 'a', name: 'a.jl', path: 'a.jl', type: 'file' };
    if(!webulaPulseArmed) webulaTogglePulse(true);
    else webulaTraceFrom(webulaSelectedNode);
  `);
  check('pulse armed after click', r.webulaPulseArmed === true);
  check('trace executed exactly once', r.TRACE_CANCEL_CALLS === 1, 'got ' + r.TRACE_CANCEL_CALLS);
  check('path traced a,b,c', r.webulaTraceNodes.has('a') && r.webulaTraceNodes.has('b') && r.webulaTraceNodes.has('c'));
}

// ---- Case 4: source-level duplicate-trace guard ----
console.log('Case 4: source-level single-trace guard');
{
  const selStart = src.indexOf('function webulaSelectNode');
  const selEnd = src.indexOf('function webulaOpenSelectedFile');
  const selBlock = src.slice(selStart, selEnd);
  const selCalls = (selBlock.match(/webulaTraceFrom\(/g) || []).length;
  check('webulaSelectNode has exactly 1 trace call', selCalls === 1, 'got ' + selCalls);

  const linkStart = src.indexOf('function webulaInspectLink');
  const linkEnd = src.indexOf('function webulaRemoveSelectedLink');
  const linkBlock = src.slice(linkStart, linkEnd);
  const linkCalls = (linkBlock.match(/webulaTraceFrom\(/g) || []).length;
  check('webulaInspectLink has exactly 1 trace call', linkCalls === 1, 'got ' + linkCalls);
}

console.log('');
if (failures > 0) { console.log(failures + ' check(s) FAILED'); process.exit(1); }
console.log('ALL CHECKS PASSED');
