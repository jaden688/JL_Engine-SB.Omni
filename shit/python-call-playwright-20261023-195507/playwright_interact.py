import asyncio
import json
import sys
from playwright.async_api import async_playwright

async def main():
    with open(sys.argv[1], 'r', encoding='utf-8') as f:
        args = json.load(f)
    url = str(args.get('url', '') or '')
    actions = args.get('actions', []) or []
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
                results.append({'type': 'navigate', 'url': page.url, 'title': await page.title(), 'status': resp.status if resp else None, 'ok': bool(resp and resp.status < 400)})
            for action in actions:
                typ = str(action.get('type', ''))
                selector = str(action.get('selector', '') or '')
                value = str(action.get('value', '') or '')
                timeout = max(100, min(int(action.get('timeout_ms', 5000)), 60000))
                try:
                    if typ == 'goto':
                        resp = await page.goto(value, wait_until=action.get('wait_until', 'domcontentloaded'), timeout=timeout)
                        item = {'type': typ, 'url': page.url, 'title': await page.title(), 'status': resp.status if resp else None, 'ok': bool(resp and resp.status < 400)}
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
    print(json.dumps({'status': 'ok' if results and all(x.get('ok', False) for x in results) else 'partial_or_failed', 'url': page.url, 'title': await_title(results), 'action_count': len(results), 'results': results, 'diagnostics': diagnostics}, ensure_ascii=False))

def await_title(results):
    for item in reversed(results):
        if item.get('title'):
            return item['title']
    return ''

if __name__ == '__main__':
    try:
        asyncio.run(main())
    except Exception as exc:
        print(json.dumps({'status': 'error', 'error': str(exc)[:1000]}, ensure_ascii=False))
        sys.exit(1)
