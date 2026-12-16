"""Mail refresh must leave the sync panel in place when the page is scrolled.

Uses the production hook and CSS without a database or external services.
"""
import base64
import os
import shutil
from pathlib import Path
from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parents[2]
source = (root / 'assets/js/hooks/mail_workspace.js').read_text()
module_url = 'data:text/javascript;base64,' + base64.b64encode(source.encode()).decode()
disclosure_source = (root / 'assets/js/hooks/reservation_disclosure.js').read_text()
disclosure_url = 'data:text/javascript;base64,' + base64.b64encode(disclosure_source.encode()).decode()
menu_source = (root / 'assets/js/hooks/mail_action_menu.js').read_text()
menu_url = 'data:text/javascript;base64,' + base64.b64encode(menu_source.encode()).decode()
css = (root / 'assets/css/mail-workspace.css').read_text()

with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    page = browser.new_page()

    for width, height in [(1280, 850), (390, 844)]:
        page.set_viewport_size({'width': width, 'height': height})
        page.set_content('''<!doctype html>
          <style>body {margin:0} #admin-workspace > header {height:100px}
            .mail-page-controls {height:120px} #mailbox-sync-status {height:500px}</style>
          <div id="admin-workspace"><header></header><main class="mail-page">
            <div class="mail-page-controls"></div>
            <section id="mail-conversations" class="mail-workspace"></section>
            <details id="mailbox-sync-status" open><summary>Schránka a synchronizace</summary></details>
          </main></div>''')
        page.add_style_tag(content=css)
        page.evaluate('''async url => {
          const {MailWorkspace} = await import(url)
          window.hook = {...MailWorkspace, el: document.querySelector('.mail-workspace')}
          hook.mounted()
        }''', module_url)
        page.wait_for_function("hook.el.style.getPropertyValue('--mail-available-height') !== ''")

        def geometry():
            return page.evaluate('''() => ({
              scroll: scrollY, height: hook.el.getBoundingClientRect().height,
              panel: document.querySelector('#mailbox-sync-status').getBoundingClientRect().top
            })''')

        page.evaluate('window.scrollTo(0, document.documentElement.scrollHeight)')
        before = geometry()
        assert before['scroll'] > 0
        for _ in range(3):
            page.evaluate('hook.updated()')
            after = geometry()
            for key in before:
                assert abs(after[key] - before[key]) <= 1, (width, key, before, after)

        # ResizeObserver must also use document coordinates when controls resize.
        page.evaluate("document.querySelector('.mail-page-controls').style.height = '150px'")
        page.wait_for_function('''height =>
          Math.abs(hook.el.getBoundingClientRect().height - (height - 30)) <= 1
        ''', arg=before['height'])
        before_resize = geometry()
        page.set_viewport_size({'width': width, 'height': height - 50})
        page.wait_for_function('''height =>
          Math.abs(hook.el.getBoundingClientRect().height - (height - 50)) <= 1
        ''', arg=before_resize['height'])
        page.evaluate('hook.destroyed()')

    # The thread snippet wraps to two lines; empty HTML paragraphs keep their height.
    for width in [1280, 390]:
        page.set_viewport_size({'width': width, 'height': 850})
        page.set_content('''<!doctype html>
          <style>p {margin:0} .fixture {width:min(18rem, 90vw); line-height:20px}</style>
          <div class="fixture">
            <span class="mail-thread-preview"></span>
            <div class="mail-rich-text"><p>First</p><p></p><p>Second</p></div>
          </div>''')
        page.add_style_tag(content=css)
        page.add_style_tag(content=(root / 'assets/css/mail-rich-text.css').read_text())
        page.locator('.mail-thread-preview').evaluate("el => el.textContent = 'Dobrý den, informace o pobytu. '.repeat(30)")
        snippet = page.locator('.mail-thread-preview').bounding_box()
        assert abs(snippet['height'] - 40) <= 1, (width, snippet)
        paragraphs = page.locator('.mail-rich-text p').all()
        assert paragraphs[1].bounding_box()['height'] >= paragraphs[0].bounding_box()['height'] - 1
        assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')

    for width in [1280, 390]:
        page.set_viewport_size({'width': width, 'height': 850})
        page.set_content('''<!doctype html>
          <div class="mail-message-body"><div class="mail-message-text">
            <div class="mail-current-text">Current answer</div>
            <details id="reader-quote" class="mail-quoted-history">
              <summary class="mail-quote-toggle" aria-label="Citované zprávy">…</summary>
              <div class="mail-quote-content"><p>From: earlier@example.org</p><p>Old body</p></div>
            </details>
            <div class="mail-current-text">Answer below the quote</div>
          </div></div>''')
        page.add_style_tag(content=css)
        page.evaluate('''async url => {
          const {ReservationDisclosure} = await import(url)
          window.quoteHook = {...ReservationDisclosure, el: document.querySelector('details')}
          quoteHook.mounted()
        }''', disclosure_url)
        quote = page.locator('.mail-quote-content')
        assert not quote.is_visible()
        assert page.get_by_text('Current answer', exact=True).is_visible()
        assert page.get_by_text('Answer below the quote', exact=True).is_visible()
        toggle = page.locator('.mail-quote-toggle')
        toggle.press('Enter')
        assert quote.is_visible()
        # A normal LiveView patch preserves the user's expanded/collapsed choice.
        for expanded in [True, False]:
            page.evaluate('''() => {
              const incoming = quoteHook.el.cloneNode(true)
              incoming.open = false
              quoteHook.beforeUpdate(incoming)
              quoteHook.el.replaceWith(incoming)
              quoteHook.el = incoming
              quoteHook.updated()
            }''')
            assert page.locator('#reader-quote').evaluate('el => el.open') == expanded
            assert quote.is_visible() == expanded
            if expanded:
                page.locator('.mail-quote-toggle').click()
        assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
        page.evaluate('quoteHook.destroyed()')

    # Changing work state dismisses the actual native popover, including after a patch.
    for width in [1280, 390]:
        page.set_viewport_size({'width': width, 'height': 850})
        page.set_content('''<!doctype html>
          <div class="mail-work-controls">
            <button popovertarget="work-menu" aria-expanded="false">Další akce</button>
            <div id="work-menu" popover class="mail-action-panel">
              <form><select name="state">
                <option value="needs_reply">Čeká na naši odpověď</option>
                <option value="waiting_guest">Čekáme na hosta</option>
                <option value="done">Vyřízeno</option>
              </select><input name="at" type="datetime-local"></form>
            </div>
          </div>''')
        page.add_style_tag(content=css)
        page.evaluate('''async url => {
          const {MailActionMenu} = await import(url)
          window.menuHook = {...MailActionMenu, el: document.querySelector('.mail-work-controls')}
          menuHook.mounted()
        }''', menu_url)
        for state in ['waiting_guest', 'done', 'needs_reply']:
            page.locator('[popovertarget]').click()
            page.wait_for_function("document.querySelector('#work-menu').matches(':popover-open')")
            page.locator('select[name=state]').select_option(state)
            page.wait_for_function("!document.querySelector('#work-menu').matches(':popover-open')")
            page.evaluate('menuHook.updated()')
            assert page.locator('[popovertarget]').get_attribute('aria-expanded') == 'false'
            assert not page.locator('#work-menu').is_visible()
        page.locator('[popovertarget]').click()
        page.locator('input[name=at]').fill('2027-01-15T10:00')
        assert page.locator('#work-menu').is_visible(), 'Reminder editing must keep the menu open'
        page.evaluate('menuHook.destroyed()')

    # Replies have no .mail-compose-form wrapper; body and signature must still be small.
    for theme in ['light', 'noir']:
        for width in [1280, 390]:
            page.set_viewport_size({'width': width, 'height': 850})
            page.set_content(f'''<!doctype html><html data-theme="{theme}"><body>
              <section aria-label="Koncept odpovědi"><form>
                <div class="mail-compose-body"><div data-editor-content class="mail-rich-text">
                  <div class="tiptap" contenteditable="true"><p>Odpověď <strong>tučně</strong></p></div>
                </div></div>
                <div data-editor-content class="mail-rich-text">
                  <div class="tiptap" contenteditable="true"><p><strong>Podpis</strong></p></div>
                </div>
              </form></section></body></html>''')
            page.add_style_tag(content=css)
            page.add_style_tag(content=(root / 'assets/css/mail-rich-text.css').read_text())
            sizes = page.locator('.tiptap, .tiptap p, .tiptap strong').evaluate_all(
                '(els) => els.map(el => getComputedStyle(el).fontSize)')
            assert all(size == '11px' for size in sizes), (theme, width, sizes)

    browser.close()
print('Mail workspace: refresh preserves scroll, panel position and height on desktop/mobile; resize still works')
