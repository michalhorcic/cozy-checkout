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
    expect(signature).to_have_css('font-size', '11px')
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
    page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
    sync_panel = page.locator('#mailbox-sync-status')
    sync_panel.locator('summary').first.click()
    sync_panel.scroll_into_view_if_needed()
    page.evaluate('window.scrollTo(0, document.documentElement.scrollHeight)')
    panel_top = sync_panel.bounding_box()['y']
    scroll_top = page.evaluate('window.scrollY')
    page.evaluate('''() => {
      window.syncPanelReopened = false
      new MutationObserver(records => {
        if (records.some(record => record.oldValue === null)) window.syncPanelReopened = true
      }).observe(document.querySelector('#mailbox-sync-status'), {
        attributes: true, attributeFilter: ['open'], attributeOldValue: true
      })
    }''')
    # Two real three-second mail refreshes must leave the sync details in place.
    page.wait_for_timeout(6500)
    expect(sync_panel).to_have_attribute('open', '')
    assert not page.evaluate('window.syncPanelReopened'), 'Refresh collapsed and reopened sync details'
    assert abs(sync_panel.bounding_box()['y'] - panel_top) <= 1, (panel_top, sync_panel.bounding_box())
    assert abs(page.evaluate('window.scrollY') - scroll_top) <= 1, (scroll_top, page.evaluate('window.scrollY'))
    sync_panel.locator('summary').first.click()
    page.evaluate('window.scrollTo(0, 0)')
    page.locator('button[phx-click=compose]').click()
    connected(page)
    body = page.get_by_role('textbox', name='Text', exact=True)
    # The collapsed signature stays mounted; check its content without opening it.
    draft_signature = page.get_by_role('textbox', name='Podpis', exact=True, include_hidden=True)
    expect(draft_signature).to_have_text('Updated House')
    compose = page.locator('.mail-compose-workspace')
    workspace = page.locator('#mail-conversations')
    actions = compose.locator('.mail-draft-actions')

    def compose_layout():
        expect(body).to_have_css('font-size', '11px')
        expect(workspace.locator('.mail-list-pane')).not_to_be_visible()
        expect(compose.locator('.mail-compose-signature')).not_to_have_attribute('open', '')
        expect(compose.locator('.mail-compose-cc')).not_to_have_attribute('open', '')
        frame = workspace.bounding_box()
        editor = body.bounding_box()
        footer = actions.bounding_box()
        assert editor['width'] >= frame['width'] * .85
        assert editor['height'] >= 240
        assert footer['y'] >= frame['y']
        assert footer['y'] + footer['height'] <= frame['y'] + frame['height'] + 1
        expect(page.get_by_role('button', name='Odeslat', exact=True)).to_be_in_viewport()
        assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')

    compose_layout()
    # Guest suggestions work in both headers and survive reopening the draft.
    to = compose.get_by_role('combobox', name='Komu', exact=True)
    to.fill('manual@example.cz, Recipient Browser')
    expect(compose.get_by_role('option')).to_have_text('Recipient Browser Guest · recipient-browser@example.cz')
    to.press('ArrowDown')
    to.press('Enter')
    expect(to).to_have_value('manual@example.cz, recipient-browser@example.cz')
    compose.locator('.mail-compose-cc > summary').click()
    cc = compose.get_by_role('combobox', name='Kopie', exact=True)
    cc.fill('recipient-browser@')
    compose.get_by_role('option', name='Recipient Browser Guest · recipient-browser@example.cz').click()
    expect(cc).to_have_value('recipient-browser@example.cz')
    page.get_by_role('button', name='Uložit koncept', exact=True).click()
    page.locator('button[phx-click=close-reply]').click()
    page.locator('button[phx-click=compose]').click()
    expect(to).to_have_value('manual@example.cz, recipient-browser@example.cz')
    expect(cc).to_have_value('recipient-browser@example.cz')
    to.fill('unknown-recipient')
    expect(compose.locator('[data-recipient-status]').first).to_contain_text('Žádný host nenalezen')
    to.fill('Recipient Browser')
    expect(compose.get_by_role('option')).to_be_visible()
    to.press('Escape')
    expect(compose.get_by_role('option')).not_to_be_visible()
    to.fill('')
    cc.fill('')
    page.get_by_role('button', name='Uložit koncept', exact=True).click()
    page.locator('button[phx-click=close-reply]').click()
    page.locator('button[phx-click=compose]').click()
    compose_layout()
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
    compose.locator('.mail-compose-signature > summary').click()
    page.get_by_role('button', name='Použít společný podpis', exact=True).click()
    expect(draft_signature).to_have_text('Newest House')
    expect(body).to_contain_text('retained')
    ack(page)
    expect(compose.locator('.mail-compose-signature')).to_have_attribute('open', '')

    # Verify durable content through the ordinary close/reopen flow. Timing of
    # delayed replacements and recovery is covered by the JS and server tests.
    page.get_by_role('button', name='Zavřít koncept', exact=True).click()
    page.locator('button[phx-click=compose]').click()
    connected(page)
    expect(body).to_contain_text('retained')
    expect(draft_signature).to_have_text('Newest House')

    # Mobile layout: the body stays spacious and send actions stay in view.
    page.set_viewport_size({'width': 390, 'height': 844})
    compose_layout()
    body.scroll_into_view_if_needed()
    assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
    expect(page.get_by_role('button', name='Tučně', exact=True).first).to_be_visible()
    settings.close()

    page.get_by_role('button', name='Zavřít koncept', exact=True).click()
    expect(workspace.locator('.mail-list-pane')).to_be_visible()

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
