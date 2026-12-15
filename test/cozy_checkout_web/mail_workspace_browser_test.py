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

    browser.close()
print('Mail workspace: refresh preserves scroll, panel position and height on desktop/mobile; resize still works')
