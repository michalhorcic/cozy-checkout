# Browser regression using the production JS/CSS in a standalone DOM fixture.
# CI runs WebKit; COZY_SCROLL_BROWSER=chromium uses a local Chromium installation.
import base64
import os
import shutil
from pathlib import Path
from playwright.sync_api import sync_playwright


def javascript_url(source):
    return 'data:text/javascript;base64,' + base64.b64encode(source.encode()).decode()


root = Path(__file__).resolve().parents[2]
module_url = javascript_url((root / 'assets/js/scroll_lock.js').read_text())


def hook_url(name):
    source = (root / f'assets/js/adventure/{name}.js').read_text()
    return javascript_url(source.replace('"../scroll_lock"', repr(module_url)))


help_url = hook_url('help_dialog')
context_url = hook_url('context_panel')
css = (root / 'assets/css/scroll_lock.css').read_text()

with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    page = browser.new_page(viewport={'width': 800, 'height': 600})
    errors = []
    page.on('pageerror', lambda e: errors.append(str(e)))
    page.set_content('''<!doctype html><style>body {margin:0} #page {height:5000px} .overlay {position:fixed;inset:0;overflow:auto;background:white} .content {height:2500px}</style>
      <button id="adventure-help-open">Help</button><main id="page"></main>
      <dialog id="help"><button>Close</button><div class="content"></div></dialog>
      <section id="context" tabindex="0" data-view="world" data-panel="continue" data-dialog-open="false"></section>''')
    page.add_style_tag(content=css)
    page.evaluate('window.scrollTo(0, 400)')
    original_top = page.locator('#page').evaluate('el => el.getBoundingClientRect().top')
    page.add_script_tag(type='module', content=f'''import {{initScrollLock, ScrollLock}} from {module_url!r};
      import {{AdventureHelp}} from {help_url!r};
      import {{AdventureContext}} from {context_url!r};
      window.manager = initScrollLock();
      window.scrollHook = ScrollLock;
      window.helpHook = {{...AdventureHelp, el: document.querySelector('#help')}};
      window.contextHook = {{...AdventureContext, el: document.querySelector('#context'), pushEvent() {{}}}};
      window.helpHook.mounted(); window.contextHook.mounted();
      window.ready = true;''')
    page.wait_for_function('window.ready')
    page.evaluate('''() => {
      document.body.style.overflow = 'auto';
      window.outer = document.createElement('div'); outer.id='outer'; outer.className='overlay';
      outer.innerHTML='<div class="content"></div>'; document.body.append(outer);
      outer.dispatchEvent(new CustomEvent('cozy:scroll-lock', {bubbles:true}));
      window.inner=document.createElement('div'); outer.append(inner);
      inner.dispatchEvent(new CustomEvent('cozy:scroll-lock', {bubbles:true}));
      inner.dispatchEvent(new CustomEvent('cozy:scroll-unlock', {bubbles:true}));
      if (!document.documentElement.classList.contains('cozy-scroll-locked')) throw Error('nested lock lost');
      if (getComputedStyle(document.body).position !== 'fixed') throw Error('body not frozen');
      if (getComputedStyle(document.documentElement).overflow === 'hidden') throw Error('document overflow changed');
    }''')
    page.mouse.move(400, 300)
    page.mouse.wheel(0, 450)
    page.wait_for_function('outer.scrollTop > 0')
    assert page.locator('#page').evaluate('el => el.getBoundingClientRect().top') == original_top
    # Simulate LiveView removing a parent without child phx-remove callbacks.
    page.evaluate('outer.remove()')
    page.wait_for_function("!document.documentElement.classList.contains('cozy-scroll-locked')")
    assert page.evaluate('document.body.style.overflow') == 'auto'
    assert page.evaluate('window.scrollY') == 400
    page.mouse.wheel(0, 400)
    page.wait_for_function('window.scrollY > 400')
    # Exercise actual native dialog hooks, including queued close/reopen events.
    page.evaluate('helpHook.onOpen()')
    page.wait_for_function("document.documentElement.classList.contains('cozy-scroll-locked')")
    page.keyboard.press('Escape')
    page.wait_for_function("!helpHook.el.open && !document.documentElement.classList.contains('cozy-scroll-locked')")
    page.evaluate('helpHook.onOpen(); helpHook.onCloseRequest(); helpHook.onOpen()')
    page.wait_for_timeout(100)
    assert page.evaluate("helpHook.el.open && document.documentElement.classList.contains('cozy-scroll-locked')")
    page.evaluate('helpHook.onCloseRequest()')
    page.wait_for_function("!document.documentElement.classList.contains('cozy-scroll-locked')")
    # Context panel hands its lock to/from another modal, then releases on desktop.
    page.evaluate("contextHook.el.dataset.panel = 'tasks'; contextHook.updated()")
    assert page.evaluate("document.documentElement.classList.contains('cozy-scroll-locked')")
    page.evaluate("helpHook.onOpen(); contextHook.el.dataset.dialogOpen = 'true'; contextHook.updated()")
    assert page.evaluate("document.documentElement.classList.contains('cozy-scroll-locked')")
    page.evaluate('helpHook.onCloseRequest()')
    page.wait_for_function("!document.documentElement.classList.contains('cozy-scroll-locked')")
    page.evaluate("contextHook.el.dataset.dialogOpen = 'false'; contextHook.updated()")
    assert page.evaluate("document.documentElement.classList.contains('cozy-scroll-locked')")
    page.set_viewport_size({'width': 1200, 'height': 700})
    page.wait_for_function("!document.documentElement.classList.contains('cozy-scroll-locked')")
    # Hook removal is idempotent and can coexist with event-owned locks.
    page.evaluate('''() => {
      const el = document.createElement('div'); document.body.append(el);
      const hook = {...scrollHook, el}; hook.mounted(); hook.mounted();
      hook.destroyed(); hook.destroyed(); el.remove();
      contextHook.destroyed(); helpHook.destroyed();
    }''')
    assert not page.evaluate("document.documentElement.classList.contains('cozy-scroll-locked')")
    assert not errors, errors
    print(f'PASS {engine}: nested overlays, inner wheel scrolling, orphan cleanup, preserved page position/styles, restored wheel scrolling, native Escape, close/reopen race, context handoff, responsive cleanup, hook cleanup')
    browser.close()
