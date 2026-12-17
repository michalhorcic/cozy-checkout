"""Saved list phone workflow and real PDF notes. Uses scroll_server.exs fixtures."""
import os
import shutil
import fitz
from playwright.sync_api import sync_playwright, expect


def wait_connected(page):
    page.wait_for_function("document.querySelector('[data-phx-main]')?.classList.contains('phx-connected')")


with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    context = browser.new_context(viewport={'width': 390, 'height': 844})
    page = context.new_page()
    page.goto('http://127.0.0.1:4002/admin/login')
    page.locator('#admin-pin').fill('654321')
    page.locator('#admin-pin-form button').click()
    page.wait_for_url('**/admin')
    page.goto('http://127.0.0.1:4002/admin/kitchen-shopping?from=2027-01-08&to=2027-01-10')
    wait_connected(page)
    page.locator('#save-shopping-list').click()
    page.wait_for_url('**/admin/kitchen-shopping/lists/*')
    wait_connected(page)
    list_url = page.url
    # New items are entered above the rows and appear in view after saving.
    page.get_by_role('button', name='Přidat položku', exact=True).first.click()
    expect(page.locator('#saved-shopping-filter + #shopping-add-item')).to_be_visible()
    expect(page.get_by_role('dialog')).to_have_count(0)
    expect(page.locator('#item_ingredient_id-search')).to_be_focused()
    expect(page.locator('button[phx-click=new_ingredient]')).to_have_text('+ Nová surovina')
    page.locator('#item_ingredient_id-search').fill('Scroll browser')
    page.locator('#item_ingredient_id-options button').first.click()
    expect(page.locator('#item_quantity')).to_be_focused()
    page.locator('#item_quantity').fill('1,25')
    page.locator('#item_notes').fill('Přidáno přímo v seznamu')
    page.locator('#shopping-item-form button[type=submit]').click()
    expect(page.locator('#shopping-item-editor')).to_have_count(0)
    added_row = page.locator('article[id^="saved-item-"]').filter(has_text='Přidáno přímo v seznamu')
    expect(added_row).to_be_in_viewport()
    expect(added_row).to_be_focused()
    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
    row = page.locator('article[id^="saved-item-"]').filter(has=page.locator('button[phx-click=edit]', has_text='kg')).first
    row_id = row.get_attribute('id')
    row.locator('button[phx-click="edit"]').click()
    expect(row.locator('#shopping-item-form')).to_be_visible()
    expect(page.get_by_role('dialog')).to_have_count(0)
    expect(page.locator('#item_quantity')).to_be_focused()
    page.locator('#item_quantity').fill('500')
    page.locator('#item_unit').select_option('g')
    note = 'Lidl, akční cena <b>poznámka</b>\n' + 'Česká dlouhá poznámka do obou sloupců. ' * 20
    page.locator('#item_notes').fill(note)
    page.locator('#shopping-item-form button[type=submit]').click()
    expect(page.locator('#shopping-item-editor')).to_have_count(0)
    page.reload()
    wait_connected(page)
    row = page.locator('#' + row_id)
    expect(row).to_contain_text('500 g')
    expect(row).to_contain_text(note.strip())
    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
    # Inspect server PDF without opening a native PDF viewer.
    response = context.request.get(list_url + '/pdf')
    assert response.status == 200
    doc = fitz.open(stream=response.body(), filetype='pdf')
    text = ''.join(sheet.get_text() for sheet in doc)
    assert 'Lidl' in text and '500 g' in text and '<b>poznámka</b>' in text
    for sheet in doc:
        for block in sheet.get_text('blocks'):
            assert block[0] >= 0 and block[2] <= sheet.rect.width
            assert block[1] >= 0 and block[3] <= sheet.rect.height
    row.locator('button[role=checkbox]').click()
    expect(page.locator('#' + row_id)).to_have_count(0)
    page.reload()
    wait_connected(page)
    expect(page.locator('#' + row_id)).to_have_count(0)
    page.locator('[name=view]').select_option('all')
    row = page.locator('#' + row_id)
    expect(row).to_be_visible()
    row.locator('summary').click()
    row.locator('button[phx-click=remove]').click()
    page.get_by_role('button', name='Vrátit', exact=True).click()
    expect(page.locator('#' + row_id)).to_contain_text('Lidl')
    # A second device sees the persisted note and completion state.
    other = browser.new_context(viewport={'width': 390, 'height': 844}, storage_state=context.storage_state())
    other_page = other.new_page()
    other_page.goto(list_url)
    wait_connected(other_page)
    expect(other_page.locator('#' + row_id)).to_have_count(0)
    other_page.locator('[name=view]').select_option('all')
    expect(other_page.locator('#' + row_id)).to_contain_text('Lidl')
    other.close()
    context.close()
    browser.close()
