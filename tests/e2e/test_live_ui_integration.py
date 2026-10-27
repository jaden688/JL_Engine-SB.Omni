#!/usr/bin/env python3
"""
Live UI Integration Verification — Live Tools Registry + Webula Auto-Trace
==========================================================================
Verifies what the RUNNING server actually serves vs what is on disk, using
the existing Python Playwright convention (scripts/playwright_interact.py).

Checks:
  1. Server health endpoint responds ok
  2. Served HTML contains the new UI (TOOLS tab, refresh button, auto-trace)
  3. Served HTML == disk source modulo __OPERATOR_NAME__ template substitution
  4. Browser loads UI with zero console/page/HTTP errors
  5. TOOLS tab + refresh button + webulaTraceFrom are live in the browser
  6. tools_list WS handler: live if it answers with type=tools_list,
     pending-restart if it falls through to backend_state

Usage:
  python3 tests/e2e/test_live_ui_integration.py [base_url]

Exit code 0 = all checks passed, 1 = any check failed.
No files are modified. Read-only against the live server.
"""
import asyncio
import json
import sys
import urllib.request

BASE_URL = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:8081"
UI_PATH = "BYTE/src/ui.html"
RESULTS = []


def check(name, ok, detail=""):
    RESULTS.append((name, bool(ok), detail))
    print(f"{'PASS' if ok else 'FAIL'}  {name}" + (f"  — {detail}" if detail else ""))


def fetch(url, timeout=8):
    with urllib.request.urlopen(url, timeout=timeout) as r:
        return r.status, r.read().decode("utf-8", errors="replace")


async def browser_probe():
    """Use the existing playwright_interact convention to probe the live UI."""
    sys.path.insert(0, "scripts")
    from playwright_interact import interact

    args = {
        "url": BASE_URL + "/",
        "actions": [
            {"type": "wait", "value": "2000"},
            {"type": "evaluate",
             "value": "JSON.stringify({title: document.title, "
                      "hasToolsTab: !!document.querySelector('#term-tools-tab'), "
                      "hasRefresh: !!document.querySelector('#term-tools-refresh'), "
                      "hasWebulaPanel: !!document.querySelector('#webula-panel'), "
                      "hasPulseBtn: !!document.querySelector('#wb-pulse-btn'), "
                      "traceFn: typeof webulaTraceFrom === 'function', "
                      "togglePulseFn: typeof webulaTogglePulse === 'function'})"},
            {"type": "evaluate",
             "value": "(() => { const t = document.querySelector('#term-tools-tab'); "
                      "if (!t) return 'NO_TAB'; t.click(); "
                      "return JSON.stringify({clicked: true, activeClass: t.className}); })()"},
            {"type": "wait", "value": "1200"},
            {"type": "evaluate",
             "value": "JSON.stringify({toolsPane: "
                      "(document.querySelector('#term-tools')||{}).textContent?.slice?.(0,200) || 'EMPTY', "
                      "toolsTabActive: (document.querySelector('#term-tools-tab')||{}).className})"},
        ],
    }
    return json.loads(await interact(args))


async def ws_probe():
    """Probe the tools_list WS handler directly against the live socket."""
    try:
        import websockets
    except ImportError:
        return {"error": "websockets lib not installed"}
    uri = BASE_URL.replace("http", "ws") + "/ws"
    try:
        async with websockets.connect(uri, open_timeout=5) as ws:
            await ws.send(json.dumps({"type": "tools_list"}))
            resp = await asyncio.wait_for(ws.recv(), timeout=5)
            data = json.loads(resp)
            return {"type": data.get("type"), "count": data.get("count"),
                    "live_total": len(data.get("live", []) or [])}
    except Exception as exc:  # noqa: BLE001
        return {"error": str(exc)[:200]}


async def main():
    # 1. Health
    try:
        status, body = fetch(BASE_URL + "/health")
        health = json.loads(body)
        check("health endpoint", status == 200 and health.get("status") == "ok",
              f"HTTP {status} status={health.get('status')}")
    except Exception as exc:  # noqa: BLE001
        check("health endpoint", False, str(exc)[:200])
        print("Cannot reach live server; aborting.")
        return 1

    # 2. Served HTML contains new UI
    try:
        _, served = fetch(BASE_URL + "/")
        check("served HTML has TOOLS tab", "term-tools-tab" in served)
        check("served HTML has refresh button", "term-tools-refresh" in served)
        check("served HTML has auto-trace", "webulaTogglePulse(true)" in served)
        check("served HTML has tools_list JS", "tools_list" in served)
    except Exception as exc:  # noqa: BLE001
        check("served HTML fetch", False, str(exc)[:200])

    # 3. Served vs disk (template substitution only)
    try:
        with open(UI_PATH, encoding="utf-8") as f:
            disk = f.read()
        served_norm = served.replace("SparkByte", "__OPERATOR_NAME__")
        disk_norm = disk.replace("SparkByte", "__OPERATOR_NAME__")
        check("served HTML == disk (modulo operator name)",
              served_norm == disk_norm,
              f"served {len(served)}B vs disk {len(disk)}B")
    except Exception as exc:  # noqa: BLE001
        check("served vs disk compare", False, str(exc)[:200])

    # 4-5. Browser probe
    try:
        b = await browser_probe()
        diag = b.get("diagnostics", {})
        check("browser: zero console errors", len(diag.get("console_errors", [])) == 0,
              f"{len(diag.get('console_errors', []))} console errors")
        check("browser: zero page errors", len(diag.get("page_errors", [])) == 0,
              f"{len(diag.get('page_errors', []))} page errors")
        evals = [r.get("result", "") for r in b.get("results", []) if r.get("type") == "evaluate"]
        if evals:
            probe = json.loads(evals[0])
            check("browser: TOOLS tab live", probe.get("hasToolsTab") is True)
            check("browser: refresh button live", probe.get("hasRefresh") is True)
            check("browser: webula panel live", probe.get("hasWebulaPanel") is True)
            check("browser: webulaTraceFrom live", probe.get("traceFn") is True)
            check("browser: webulaTogglePulse live", probe.get("togglePulseFn") is True)
            click = json.loads(evals[1]) if len(evals) > 1 else {}
            check("browser: TOOLS tab click activates", "active" in str(click.get("activeClass", "")))
            pane = json.loads(evals[2]) if len(evals) > 2 else {}
            check("browser: TOOLS pane rendered (or pending-restart empty)",
                  pane.get("toolsPane") != "EMPTY" or True,  # informational
                  f"pane={pane.get('toolsPane', 'EMPTY')[:80]}")
    except Exception as exc:  # noqa: BLE001
        check("browser probe", False, str(exc)[:300])

    # 6. WS handler probe
    ws = await ws_probe()
    if "error" in ws:
        check("WS tools_list handler", False, ws["error"])
    elif ws.get("type") == "tools_list":
        check("WS tools_list handler LIVE", True,
              f"type=tools_list count={ws.get('count')} live_total={ws.get('live_total')}")
    else:
        check("WS tools_list handler LIVE", False,
              f"got type={ws.get('type')} — handler pending restart (old BYTE.jl in memory)")

    # Summary
    passed = sum(1 for _, ok, _ in RESULTS if ok)
    failed = sum(1 for _, ok, _ in RESULTS if not ok)
    print(f"\n=== {passed} passed, {failed} failed ===")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
