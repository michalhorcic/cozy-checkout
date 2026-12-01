"""Exercise the actual ingredient form, LiveView patches and production assets.

Start MIX_ENV=test mix run --no-start test/browser/scroll_server.exs first.
WebKit is the default; set COZY_SCROLL_BROWSER=chromium for local Chromium.
"""
import os
import shutil
import time
import urllib.error
import urllib.request
import uuid

from playwright.sync_api import sync_playwright

base_url = 'http://127.0.0.1:4002'
for attempt in range(120):
    try:
        urllib.request.urlopen(base_url + '/admin/login', timeout=1).close()
        break
    except (urllib.error.URLError, TimeoutError):
        if attempt == 119:
            raise
        time.sleep(0.5)

with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    page = browser.new_page(viewport={'width': 1280, 'height': 800})
    errors = []
    page.on('pageerror', lambda error: errors.append(str(error)))
    page.goto(base_url + '/admin/ingredients')
    page.locator('#admin-pin').fill('654321')
    page.locator('#admin-pin-form button').click()
    page.wait_for_url('**/admin/ingredients')
    page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")

    # Hidden full-screen markup is common for dialogs. Its mere presence must
    # not lock the page; only an active owner may acquire a scroll lock.
    page.evaluate("""() => {
      const hiddenOverlay = document.createElement('div');
      hiddenOverlay.id = 'inactive-overlay-regression';
      hiddenOverlay.className = 'fixed inset-0';
      hiddenOverlay.hidden = true;
      document.body.append(hiddenOverlay);
    }""")
    assert page.evaluate("getComputedStyle(document.body).overflow !== 'hidden'"), \
        'A hidden, inactive overlay must not apply a CSS-only body scroll lock'
    page.locator('#inactive-overlay-regression').evaluate('el => el.remove()')

    def assert_scroll_restored():
        page.locator('#ingredient-modal').wait_for(state='detached')
        page.wait_for_function("!document.documentElement.classList.contains('cozy-scroll-locked')")
        assert page.evaluate("getComputedStyle(document.body).position !== 'fixed'")
        assert page.evaluate("getComputedStyle(document.body).overflow !== 'hidden'"), \
            'No CSS-only lock may remain after the modal is removed'
        start = page.evaluate('window.scrollY')
        # Keep the pointer where the save/close button was. Moving it can hide
        # Safari hit-testing problems after a fixed overlay disappears.
        page.mouse.wheel(0, 400)
        page.wait_for_function('start => window.scrollY > start', arg=start)

    for _ in range(3):
        page.locator('#new-ingredient').click()
        page.locator('#ingredient-form').wait_for()
        page.wait_for_function("getComputedStyle(document.body).position === 'fixed'")
        assert page.evaluate("getComputedStyle(document.documentElement).overflow !== 'hidden'")
        name = 'Scroll regression ' + str(uuid.uuid4())
        page.locator('#ingredient_name').fill(name)
        page.locator('#ingredient_category_id-search').fill('Browser fixture')
        page.locator('#ingredient_category_id-options').get_by_role(
            'button', name='Browser fixture', exact=True
        ).click()
        page.get_by_role('button', name='Uložit surovinu').click()
        page.wait_for_url('**/admin/ingredients')
        assert_scroll_restored()
        assert page.locator('#ingredient-list').get_by_text(name, exact=True).count() == 1

    # Flash notices must not lock scrolling while shown, hovered or dismissed.
    notice = page.locator('#flash-success')
    notice.hover()
    start = page.evaluate('window.scrollY')
    page.mouse.wheel(0, 200)
    page.wait_for_function('start => window.scrollY > start', arg=start)
    notice.locator('button').click()
    notice.wait_for(state='detached')
    assert_scroll_restored()

    # Editing from a scrolled list must return to the same viewport, not its top.
    page.evaluate('window.scrollTo(0, 1200)')
    edit = page.locator('#ingredient-list article a').nth(15)
    edit.scroll_into_view_if_needed()
    previous_top = page.evaluate('window.scrollY')
    edit.click()
    page.locator('#ingredient-form').wait_for()
    page.locator('#ingredient_notes').fill('Scroll position regression')
    page.get_by_role('button', name='Uložit surovinu').click()
    page.wait_for_url('**/admin/ingredients')
    page.locator('#ingredient-modal').wait_for(state='detached')
    assert abs(page.evaluate('window.scrollY') - previous_top) <= 1
    assert_scroll_restored()

    # Cancel via the actual shared modal close binding as well as a server save.
    page.locator('#new-ingredient').click()
    page.locator('#ingredient-form').wait_for()
    page.locator('#ingredient-modal-container > div > button').first.click()
    page.wait_for_url('**/admin/ingredients')
    assert_scroll_restored()
    assert not errors, errors
    print(f'PASS {engine}: ingredient create/save x3, edit/position restore, cancel, real LiveView patches and wheel scrolling')
    browser.close()
