"""Mailbox editor regressions against the isolated CI LiveView fixture.

Uses the server started by test/browser/scroll_server.exs. SMTP is disabled.
"""
import os
import shutil
from playwright.sync_api import sync_playwright, expect

BASE = 'http://127.0.0.1:4002'

with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    context = browser.new_context(viewport={'width': 1280, 'height': 850})
    page = context.new_page()
    errors = []
    page.on('pageerror', lambda error: errors.append(str(error)))
    page.on('dialog', lambda dialog: dialog.accept('https://example.org/info') if dialog.type == 'prompt' else dialog.accept())
    page.goto(BASE + '/admin/correspondence/signature')
    page.locator('#admin-pin').fill('654321')
    page.locator('#admin-pin-form button').click()
    page.wait_for_url('**/admin/correspondence/signature')

    def connected(tab):
        tab.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
        tab.locator('.tiptap').first.wait_for()

    def ack(tab):
        tab.wait_for_function("""() => [...document.querySelectorAll('[phx-hook="MailRichText"]')].every(el =>
            el.querySelector('[data-editor-sequence]').value === el.dataset.sequence)""")

    def replace(editor, value):
        editor.click()
        editor.press('Control+a')
        editor.press('Backspace')
        editor.press_sequentially(value)

    connected(page)
    signature = page.get_by_role('textbox', name='Podpis', exact=True)
    replace(signature, 'Browser House')
    signature.press('Control+a')
    signature.press('Control+b')
    page.get_by_role('button', name='Uložit podpis', exact=True).click()
    expect(page.locator('[data-draft-saved]')).to_be_visible()
    expect(page.locator('details strong')).to_have_text('Browser House')

    # Two windows: saving a stale shared signature preserves the local editor.
    stale = context.new_page()
    stale.goto(BASE + '/admin/correspondence/signature')
    connected(stale)
    replace(signature, 'Updated House')
    page.get_by_role('button', name='Uložit podpis', exact=True).click()
    expect(page.locator('[data-draft-saved]')).to_be_visible()
    replace(stale.get_by_role('textbox', name='Podpis', exact=True), 'Local signature')
    stale.get_by_role('button', name='Uložit podpis', exact=True).click()
    expect(stale.get_by_role('alert')).to_contain_text('Podpis se změnil')
    expect(stale.get_by_role('textbox', name='Podpis', exact=True)).to_have_text('Local signature')
    expect(stale.get_by_role('button', name='Uložit podpis', exact=True)).to_be_disabled()
    stale.close()

    page.goto(BASE + '/admin/correspondence?scope=all')
    # The standalone inbox leaves its pagination inside the viewport, including
    # after resizing and expanding/collapsing mobile navigation.
    for width, height in [(1440, 900), (1280, 850), (390, 844)]:
        page.set_viewport_size({'width': width, 'height': height})
        page.wait_for_function("""() => {
            const box = document.querySelector('.mail-workspace').getBoundingClientRect();
            return box.height >= 384 && box.bottom <= window.innerHeight;
        }""")
        assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
    page.locator('#admin-mobile-navigation > summary').click()
    page.locator('#admin-mobile-navigation > summary').click()
    page.wait_for_function("document.querySelector('.mail-workspace').getBoundingClientRect().bottom <= window.innerHeight")
    page.set_viewport_size({'width': 1280, 'height': 850})
    page.locator('button[phx-click=compose]').click()
    connected(page)
    body = page.get_by_role('textbox', name='Text', exact=True)
    draft_signature = page.get_by_role('textbox', name='Podpis', exact=True)
    expect(draft_signature).to_have_text('Updated House')
    replace(body, 'First line')
    body.press('Control+a')
    body.press('Control+b')
    body.press('End')
    body.press('Enter')
    body.press('Control+b')
    body.press_sequentially('Second line')
    body.press('Control+a')
    body.press('Control+i')
    page.get_by_role('button', name='Uložit koncept', exact=True).click()
    ack(page)
    expect(body.locator('strong')).to_contain_text('First line')
    expect(body.locator('em')).not_to_have_count(0)

    # A save ACK must preserve selection and undo history.
    body.press('End')
    body.press_sequentially('!')
    ack(page)
    body.press_sequentially('?')
    body.press('Control+z')
    expect(body).not_to_contain_text('?')
    body.press('Control+Shift+z')
    expect(body).to_contain_text('?')
    ack(page)
    body.press('Control+a')
    page.get_by_role('button', name='Odrážky', exact=True).first.click()
    expect(body.locator('ul li')).not_to_have_count(0)
    ack(page)

    body.press('Control+a')
    page.get_by_role('button', name='Odkaz', exact=True).first.click()
    expect(body.locator('a').first).to_have_attribute('href', 'https://example.org/info')
    ack(page)

    # Submit immediately after typing: latest content is in named inputs.
    body.press('End')
    body.press_sequentially(' LAST')
    page.get_by_role('button', name='Uložit koncept', exact=True).click()
    ack(page)
    page.get_by_role('button', name='Zavřít koncept', exact=True).click()
    page.locator('button[phx-click=compose]').click()
    connected(page)
    expect(body).to_contain_text('LAST')
    expect(body.locator('ul li')).not_to_have_count(0)

    # A shared signature change cannot rewrite an existing draft. Explicit use
    # must preserve unsaved body changes and replace only the signature.
    settings = context.new_page()
    settings.goto(BASE + '/admin/correspondence/signature')
    connected(settings)
    replace(settings.get_by_role('textbox', name='Podpis', exact=True), 'Newest House')
    settings.get_by_role('button', name='Uložit podpis', exact=True).click()
    expect(settings.locator('[data-draft-saved]')).to_be_visible()
    expect(draft_signature).to_have_text('Updated House')
    body.click()
    body.press('Control+End')
    body.press_sequentially(' retained')
    page.evaluate('window.liveSocket.enableLatencySim(250)')
    page.get_by_role('button', name='Použít společný podpis', exact=True).click()
    body.click()
    body.press('Control+End')
    body.press_sequentially(' newer')
    expect(draft_signature).to_have_text('Newest House')
    expect(body).to_contain_text('retained newer')
    ack(page)

    page.evaluate('window.liveSocket.disableLatencySim()')

    # Reconnect retains both editors and form recovery includes their HTML.
    page.evaluate('window.liveSocket.disconnect()')
    body.click()
    body.press('Control+End')
    body.press_sequentially(' offline')
    draft_signature.click()
    draft_signature.press('End')
    draft_signature.press_sequentially(' individual')
    page.evaluate('window.liveSocket.connect()')
    connected(page)
    expect(body).to_contain_text('offline')
    expect(draft_signature).to_contain_text('individual')
    page.get_by_role('button', name='Uložit koncept', exact=True).click()
    ack(page)

    # Mobile layout: both toolbars remain usable with no horizontal page scroll.
    page.set_viewport_size({'width': 390, 'height': 844})
    body.scroll_into_view_if_needed()
    assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
    expect(page.get_by_role('button', name='Tučně', exact=True).first).to_be_visible()
    settings.close()

    page.goto(BASE + '/admin')
    page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
    attention = page.locator('#dashboard-attention')
    expect(attention).not_to_have_attribute('open', '')
    # The isolated fixture disables IMAP. Dispatching the regular quick-sync
    # event still patches the LiveView and displays its disabled-status notice.
    sync = page.locator('button[phx-click="quick-sync"]')
    for expanded in [True, False, True]:
        attention.locator('summary').click()
        sync.evaluate('el => el.disabled = false')
        sync.click()
        expect(page.locator('#flash-info')).to_contain_text('Synchronizace není nakonfigurovaná.')
        assert attention.evaluate('el => el.open') == expanded
        page.locator('#flash-info button').click()
    assert not errors, errors
    browser.close()
