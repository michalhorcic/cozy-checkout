"""Reply source, focus and scroll regressions against the isolated mail fixture."""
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
    page = browser.new_page(viewport={'width': 1440, 'height': 950})
    errors = []
    page.on('pageerror', lambda error: errors.append(str(error)))
    page.goto(BASE + '/admin/correspondence?scope=all')
    page.locator('#admin-pin').fill('654321')
    page.locator('#admin-pin-form button').click()
    page.wait_for_url('**/admin/correspondence?scope=all')
    page.get_by_role('button').filter(has_text='Browser reply workspace').first.click()

    messages = page.locator('.mail-messages > .mail-message')
    expect(messages).to_have_count(4)
    latest = messages.last
    trigger = latest.get_by_role('button', name='Odpovědět', exact=True)
    trigger.scroll_into_view_if_needed()
    reader = page.locator('.mail-open-thread > .mail-reader-scroll')
    before = reader.evaluate('(el) => el.scrollTop')
    assert before > 0
    trigger.click()

    source = page.get_by_role('article', name='Zpráva, na kterou odpovídáte')
    editor_pane = page.locator('.mail-reply-workspace > .mail-reply-editor')
    body = page.get_by_role('textbox', name='Text', exact=True)
    expect(body).to_be_focused()
    expect(body).to_be_in_viewport()
    expect(source).to_contain_text('Source question 4')
    expect(page.locator('.mail-list-pane')).not_to_be_visible()
    expect(page.locator('.mail-reader-header')).not_to_be_visible()
    left = source.bounding_box()
    right = editor_pane.bounding_box()
    assert left['x'] + left['width'] <= right['x'] + 2
    assert abs(left['y'] - right['y']) < 2

    # Source and draft scroll independently. Saving cannot steal focus or scroll.
    editor_top = editor_pane.evaluate('(el) => el.scrollTop')
    source.evaluate('(el) => el.scrollTop = 500')
    assert source.evaluate('(el) => el.scrollTop') > 0
    assert editor_pane.evaluate('(el) => el.scrollTop') == editor_top
    body.press_sequentially('Reply with the source in view')
    page.wait_for_function("""() => [...document.querySelectorAll('[phx-hook="MailRichText"]')].every(el =>
        el.querySelector('[data-editor-sequence]').value === el.dataset.sequence)""")
    expect(body).to_be_focused()
    assert source.evaluate('(el) => el.scrollTop') == 500

    page.get_by_role('button', name='Zavřít koncept', exact=True).click()
    expect(page.locator('.mail-reply-workspace')).to_have_count(0)
    expect(page.locator('.mail-list-pane')).to_be_visible()
    expect(trigger).to_be_focused()
    page.wait_for_function('(top) => Math.abs(document.querySelector(".mail-open-thread > .mail-reader-scroll").scrollTop - top) < 2', arg=before)

    # Explicit reply to an older message must preview that message, not the latest.
    older = messages.first.get_by_role('button', name='Odpovědět', exact=True)
    older.click()
    expect(source).to_contain_text('Source question 1')
    expect(source).not_to_contain_text('Source question 4')
    expect(body).to_be_focused()
    page.get_by_role('button', name='Zavřít koncept', exact=True).click()
    trigger.click()
    expect(body).to_contain_text('Reply with the source in view')

    # Recovery preserves form identity and the source alongside the saved body.
    page.evaluate('window.liveSocket.disconnect()')
    page.wait_for_function("!window.liveSocket.isConnected()")
    page.evaluate('window.liveSocket.connect()')
    page.wait_for_function("window.liveSocket.isConnected() && document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
    expect(source).to_contain_text('Source question 4')
    expect(body).to_contain_text('Reply with the source in view')
    expect(page.locator('.mail-list-pane')).not_to_be_visible()

    # On a narrow viewport the source stays above the independently scrolling draft.
    page.set_viewport_size({'width': 390, 'height': 844})
    body.click()
    expect(source).to_be_in_viewport()
    expect(body).to_be_in_viewport()
    upper = source.bounding_box()
    lower = editor_pane.bounding_box()
    assert upper['y'] + upper['height'] <= lower['y'] + 2
    assert source.evaluate('''el => {
        const text = el.querySelector('.whitespace-pre-wrap').firstChild
        const range = document.createRange()
        range.setStart(text, 0)
        range.setEnd(text, 'Source question 4'.length)
        return range.getBoundingClientRect().bottom <= el.getBoundingClientRect().bottom
    }'''), 'The original question must be visible, not just its metadata'
    assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
    expect(page.get_by_role('button', name='Zavřít koncept', exact=True)).to_be_in_viewport()
    assert not errors, errors
    browser.close()
