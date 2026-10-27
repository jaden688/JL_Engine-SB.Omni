import asyncio
import json
import sys
import os
import tempfile
import subprocess
from playwright.async_api import async_playwright

async def interact(args):
    if not isinstance(args, dict):
        return json.dumps({'status': 'error', 'error': 'Request must be a JSON object'}, ensure_ascii=False)
    url = str(args.get('url', '') or '')
    actions = args.get('actions', []) or []
    if not isinstance(actions, list):
        return json.dumps({'status': 'error', 'error': 'actions must be a list'}, ensure_ascii=False)
    results = []
    diagnostics = {'console_errors': [], 'page_errors': [], 'failed_requests': [], 'http_errors': []}
    async with async_playwright() as p:
        browser = await p.chromium.launch(headless=True)
        context = await browser.new_context(viewport={'width': 1280, 'height': 720})
        page = await context.new_page()
        page.on('console', lambda msg: diagnostics['console_errors'].append(msg.text[:300]) if msg.type == 'error' else None)
        page.on('pageerror', lambda exc: diagnostics['page_errors'].append(str(exc)[:300]))
        page.on('requestfailed', lambda req: diagnostics['failed_requests'].append({'url': req.url[:300], 'error': (req.failure or '')[:200]}))
        page.on('response', lambda res: diagnostics['http_errors'].append({'status': res.status, 'url': res.url[:300]}) if res.status >= 400 else None)
        try:
            if url:
                resp = await page.goto(url, wait_until='domcontentloaded', timeout=30000)
                results.append({'type': 'navigate', 'url': page.url, 'title': await page.title(), 'status': resp.status if resp else None, 'ok': (resp is None or resp.status < 400)})
            for action in actions:
                if not isinstance(action, dict):
                    results.append({'type': 'invalid', 'ok': False, 'error': 'Each action must be an object'})
                    continue
                typ = str(action.get('type', ''))
                selector = str(action.get('selector', '') or '')
                value = str(action.get('value', '') or '')
                try:
                    timeout = max(100, min(int(action.get('timeout_ms', 5000)), 60000))
                    if typ == 'goto':
                        resp = await page.goto(value, wait_until=action.get('wait_until', 'domcontentloaded'), timeout=timeout)
                        item = {'type': typ, 'url': page.url, 'title': await page.title(), 'status': resp.status if resp else None, 'ok': (resp is None or resp.status < 400)}
                    elif typ == 'click':
                        await page.locator(selector).click(timeout=timeout); item = {'type': typ, 'selector': selector, 'ok': True}
                    elif typ == 'fill':
                        await page.locator(selector).fill(value, timeout=timeout); item = {'type': typ, 'selector': selector, 'ok': True}
                    elif typ == 'type':
                        await page.locator(selector).press_sequentially(value, timeout=timeout); item = {'type': typ, 'selector': selector, 'ok': True}
                    elif typ == 'press':
                        await page.locator(selector).press(value, timeout=timeout); item = {'type': typ, 'selector': selector, 'key': value, 'ok': True}
                    elif typ == 'wait':
                        await page.wait_for_timeout(max(0, min(int(float(value or '1000')), 60000))); item = {'type': typ, 'ok': True}
                    elif typ == 'wait_for':
                        await page.locator(selector).wait_for(timeout=timeout); item = {'type': typ, 'selector': selector, 'ok': True}
                    elif typ == 'read':
                        content = await (page.locator(selector).inner_text(timeout=timeout) if selector else page.locator('body').inner_text(timeout=timeout))
                        item = {'type': typ, 'content': content[:5000], 'ok': True}
                    elif typ == 'screenshot':
                        path = str(action.get('path', '/tmp/sparkbyte_playwright.png'))
                        await page.screenshot(path=path, full_page=True, timeout=timeout); item = {'type': typ, 'path': path, 'ok': True}
                    elif typ == 'evaluate':
                        result = await page.evaluate(value); item = {'type': typ, 'result': str(result)[:2000], 'ok': True}
                    elif typ == 'select':
                        await page.locator(selector).select_option(value, timeout=timeout); item = {'type': typ, 'selector': selector, 'value': value, 'ok': True}
                    else:
                        item = {'type': typ, 'ok': False, 'error': 'Unknown action type'}
                except Exception as exc:
                    item = {'type': typ, 'ok': False, 'error': str(exc)[:400]}
                results.append(item)
        finally:
            await browser.close()
    return json.dumps({'status': 'ok' if results and all(x.get('ok', False) for x in results) else 'partial_or_failed', 'url': page.url, 'title': await_title(results), 'action_count': len(results), 'results': results, 'diagnostics': diagnostics}, ensure_ascii=False)

def run_json(raw_args):
    """PythonCall entry point: accept JSON and run the async Playwright workflow."""
    try:
        return asyncio.run(interact(json.loads(raw_args)))
    except Exception as exc:
        return json.dumps({'status': 'error', 'error': str(exc)[:1000]}, ensure_ascii=False)

def run_isolated_json(raw_args):
    """PythonCall bridge: hand the request to a clean Python process for asyncio/Chromium."""
    path = None
    try:
        with tempfile.NamedTemporaryFile('w', encoding='utf-8', suffix='.json', delete=False) as handle:
            handle.write(raw_args)
            path = handle.name
        completed = subprocess.run(
            [sys.executable, os.path.abspath(__file__), path],
            capture_output=True, text=True, timeout=75, check=False,
        )
        if completed.returncode != 0:
            return json.dumps({'status': 'error', 'error': (completed.stderr or completed.stdout or 'Playwright worker exited nonzero')[-2000:]}, ensure_ascii=False)
        output = completed.stdout.strip().splitlines()
        return output[-1] if output else json.dumps({'status': 'error', 'error': 'Playwright worker returned no output'})
    except Exception as exc:
        return json.dumps({'status': 'error', 'error': str(exc)[:1000]}, ensure_ascii=False)
    finally:
        if path:
            try: os.unlink(path)
            except OSError: pass

async def research(args):
    """Multi-URL extraction: visit each URL in one browser session, pull title/text/links."""
    if not isinstance(args, dict):
        return json.dumps({'status': 'error', 'error': 'Request must be a JSON object'}, ensure_ascii=False)
    urls = args.get('urls', []) or []
    if isinstance(urls, str):
        urls = [u.strip() for u in urls.replace(';', '\n').replace(',', '\n').splitlines() if u.strip()]
    if not isinstance(urls, list) or not urls:
        return json.dumps({'status': 'error', 'error': 'urls must be a non-empty list'}, ensure_ascii=False)
    try:
        max_chars = max(200, min(int(args.get('max_chars', 5000) or 5000), 20000))
    except (TypeError, ValueError):
        max_chars = 5000
    include_links = bool(args.get('include_links', False))
    results = []
    async with async_playwright() as p:
        browser = await p.chromium.launch(headless=True)
        context = await browser.new_context(viewport={'width': 1280, 'height': 720})
        page = await context.new_page()
        try:
            for url in urls:
                entry = {'url': url, 'ok': False}
                try:
                    resp = await page.goto(url, wait_until='domcontentloaded', timeout=30000)
                    entry['status'] = resp.status if resp else None
                    entry['title'] = (await page.title())[:300]
                    entry['final_url'] = page.url
                    entry['ok'] = (resp is None or resp.status < 400)
                    text = await page.locator('body').inner_text(timeout=10000)
                    entry['text'] = text[:max_chars]
                    if include_links:
                        links = await page.eval_on_selector_all(
                            'a',
                            'els => els.map(e => ({href: e.href, text: (e.innerText || "").trim().slice(0,120)})).filter(l => l.href && l.href.startsWith("http"))'
                        )
                        entry['links'] = links[:50]
                except Exception as exc:
                    entry['error'] = str(exc)[:400]
                results.append(entry)
        finally:
            await browser.close()
    ok_count = sum(1 for r in results if r.get('ok'))
    return json.dumps({'status': 'ok' if ok_count == len(results) else 'partial',
                       'count': len(results), 'ok_count': ok_count, 'results': results}, ensure_ascii=False)


def run_research_json(raw_args):
    """PythonCall entry point for web_research: JSON in, JSON out."""
    try:
        return asyncio.run(research(json.loads(raw_args)))
    except Exception as exc:
        return json.dumps({'status': 'error', 'error': str(exc)[:1000]}, ensure_ascii=False)


def main():
    with open(sys.argv[1], 'r', encoding='utf-8') as f:
        print(run_json(f.read()))

def await_title(results):
    for item in reversed(results):
        if item.get('title'):
            return item['title']
    return ''

if __name__ == '__main__':
    try:
        main()
    except Exception as exc:
        print(json.dumps({'status': 'error', 'error': str(exc)[:1000]}, ensure_ascii=False))
        sys.exit(1)
