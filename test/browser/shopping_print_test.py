"""WebKit print snapshots must remain visible and leave the live opener intact.

Exercises print media transitions and the real window.print call. Headless WebKit
does not provide macOS Safari's native print dialog.
"""
import os
import re
import shutil
from playwright.sync_api import sync_playwright, expect

base_url = 'http://127.0.0.1:4002'
style_signature = """() => {
  const layout = getComputedStyle(document.querySelector('#food-layout'));
  const row = getComputedStyle(document.querySelector('.shopping-item-summary'));
  return {
    theme: document.documentElement.dataset.theme,
    background: layout.backgroundColor,
    color: layout.color,
    display: row.display,
    fonts: row.fontFamily,
    stylesheets: [...document.querySelectorAll('link[rel=stylesheet]')].map(link => link.href)
  };
}"""

with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    for theme in ['noir', 'light']:
        context = browser.new_context(viewport={'width': 1280, 'height': 800})
        context.add_init_script(f"localStorage.setItem('cozy-design', '{theme}')")
        page = context.new_page()
        errors = []
        context.on('page', lambda opened: opened.on('pageerror', lambda error: errors.append(str(error))))
        page.on('pageerror', lambda error: errors.append(str(error)))
        page.goto(base_url + '/admin/login')
        page.locator('#admin-pin').fill('654321')
        page.locator('#admin-pin-form button').click()
        page.wait_for_url('**/admin')
        page.goto(base_url + '/admin/kitchen-shopping?from=2027-01-08&to=2027-01-10')
        page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
        page.locator('#shopping-selection > summary').click()
        group = page.locator('[name="range[booking]"] option').filter(has_text='Safari print booking').last
        page.locator('[name="range[booking]"]').select_option(group.get_attribute('value'))
        page.locator('#generate-shopping-list').click()
        expect(page.locator('[data-shopping-check]')).to_have_count(2)
        page.locator('[name="filter[search]"]').fill('Safari print')
        page.locator('[name="filter[mode]"]').select_option('Sezona')
        expect(page.locator('#print-filtered-shopping-list')).to_have_attribute('href', re.compile('mode=Sezona'))
        salt = page.locator('[data-shopping-row]').filter(has_text='Safari print salt')
        # Search still has focus: WebKit emits another identical filter change
        # on mousedown. It must not replace the checkbox before mouseup/click.
        salt.locator('[data-shopping-check]').check()
        expect(salt.locator('[data-shopping-check]')).to_be_checked()
        expect(page.locator('#shopping-checked-count')).to_have_text('1')
        original_styles = page.evaluate(style_signature)
        assert original_styles['theme'] == theme

        for link_id, count in [('print-shopping-list', 2), ('print-filtered-shopping-list', 2), ('print-unchecked-shopping-list', 1)]:
            with page.expect_popup() as popup:
                page.locator('#' + link_id).click()
            printed = popup.value
            sockets = []
            printed.on('websocket', lambda socket: sockets.append(socket.url))
            printed.wait_for_load_state('networkidle')
            expect(printed.locator('[data-shopping-row]')).to_have_count(count)
            expect(printed.locator('link[rel="stylesheet"]')).to_have_count(1)
            expect(printed.locator('link[rel="stylesheet"]')).to_have_attribute('href', '/assets/js/shopping_print.css')
            assert printed.evaluate('typeof window.liveSocket') == 'undefined'
            assert printed.evaluate('window.opener === null')
            assert printed.locator('script[src*="/assets/js/app"]').count() == 0
            before = printed.locator('#shopping-rows').inner_html()
            for _ in range(2):
                printed.locator('#print-shopping').click()
                printed.emulate_media(media='print')
                expect(printed.locator('#print-shopping')).to_be_hidden()
                for row in printed.locator('.shopping-item').all():
                    expect(row).to_be_visible()
                printed.emulate_media(media='screen')
                expect(printed.locator('#print-shopping')).to_be_visible()
                assert printed.locator('#shopping-rows').inner_html() == before
                assert page.evaluate(style_signature) == original_styles
                expect(salt.locator('[data-shopping-check]')).to_be_checked()
            # No socket, timer or background refresh can replace this snapshot.
            printed.wait_for_timeout(3500)
            assert printed.locator('#shopping-rows').inner_html() == before
            assert not sockets, sockets
            printed.close()
            page.bring_to_front()
            assert page.evaluate(style_signature) == original_styles
            expect(salt.locator('[data-shopping-check]')).to_be_checked()
        assert not errors, errors
        context.close()
    browser.close()
print('Shopping print: all variants, WebKit print/screen cycles, stable snapshots and unchanged opener styles/checks passed in both themes')
