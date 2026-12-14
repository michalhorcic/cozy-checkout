"""Exercise actual LiveView joins and inline persistence without HTTPS-only APIs.

Uses the isolated scroll_server.exs fixture. No production service or paid API.
"""
import os
import shutil
from playwright.sync_api import sync_playwright, expect

base_url = 'http://127.0.0.1:4002'
with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    for blocked_storage in [False, True]:
        context = browser.new_context(viewport={'width': 1280, 'height': 800})
        # localhost is considered secure by browsers. Explicitly emulate LAN HTTP.
        context.add_init_script("""
          Object.defineProperty(globalThis.crypto, 'randomUUID', {value: undefined, configurable: true});
        """)
        if blocked_storage:
            context.add_init_script("""
              Object.defineProperty(window, 'sessionStorage', {get() { throw new DOMException('Storage blocked', 'SecurityError') }});
            """)
        page = context.new_page()
        errors = []
        page.on('pageerror', lambda error: errors.append(str(error)))
        page.goto(base_url + '/admin/bookings')
        page.locator('#admin-pin').fill('654321')
        page.locator('#admin-pin-form button').click()
        page.wait_for_url('**/admin/bookings')
        page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
        row = page.locator('tr[id^="booking-row-"]').filter(has_text='Browser attention fixture')
        row.locator('select[id^="catering-plan-input-"]').select_option('half_board')
        adults = row.locator('input[id^="catering-adults-"]')
        value = '14' if blocked_storage else '13'
        adults.fill(value)
        adults.press('Tab')
        expect(adults).to_have_attribute('value', value)
        page.reload()
        page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
        row = page.locator('tr[id^="booking-row-"]').filter(has_text='Browser attention fixture')
        expect(row.locator('input[id^="catering-adults-"]')).to_have_value(value)
        page.evaluate("window.dispatchEvent(new CustomEvent('phx:page-loading-start', {detail: {kind: 'error'}}))")
        page.wait_for_function("Array.from(document.querySelectorAll('canvas')).every(c => getComputedStyle(c).display === 'none')")
        assert not errors, errors
        context.close()
    browser.close()
print('LAN HTTP: LiveView connected, inline counts persisted after reload, storage fallback and progress bar passed')
